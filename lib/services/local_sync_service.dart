import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/estimate_model.dart';

class BusinessProfile {
  final String businessName;
  final String businessContact;
  final double defaultTaxRate;
  final String tier;
  final String openAiApiKey;

  BusinessProfile({
    this.businessName = 'EW Field Services',
    this.businessContact = 'Licensed & Insured Contractor',
    this.defaultTaxRate = 0.0,
    this.tier = 'free',
    this.openAiApiKey = '',
  });

  Map<String, dynamic> toJson() => {
        'business_name': businessName,
        'business_contact': businessContact,
        'default_tax_rate': defaultTaxRate,
        'tier': tier,
        'openai_api_key': openAiApiKey,
      };

  factory BusinessProfile.fromJson(Map<String, dynamic> json) => BusinessProfile(
        businessName: json['business_name']?.toString() ?? 'EW Field Services',
        businessContact: json['business_contact']?.toString() ?? 'Licensed & Insured Contractor',
        defaultTaxRate: (json['default_tax_rate'] as num?)?.toDouble() ?? 0.0,
        tier: json['tier']?.toString() ?? 'free',
        openAiApiKey: json['openai_api_key']?.toString() ?? '',
      );
}

class LocalSyncService {
  static const String _storageKey = 'field_notes_offline_estimates_v1';
  static const String _profileKey = 'field_notes_business_profile_v1';

  Future<BusinessProfile> getBusinessProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profileKey);
    if (raw == null || raw.isEmpty) return BusinessProfile();
    return BusinessProfile.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
  }

  Future<void> saveBusinessProfile(BusinessProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_profileKey, jsonEncode(profile.toJson()));

    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user != null) {
        await client.from('profiles').upsert({
          'id': user.id,
          'business_name': profile.businessName,
          'business_phone': profile.businessContact,
          'default_tax_rate': profile.defaultTaxRate,
          'tier': profile.tier,
          'updated_at': DateTime.now().toIso8601String(),
        });
      }
    } catch (_) {}
  }

  Future<int> getCurrentMonthQuoteCount() async {
    final all = await getAllEstimates();
    final now = DateTime.now();
    return all.where((e) => e.updatedAt.year == now.year && e.updatedAt.month == now.month).length;
  }

  Future<void> saveEstimateOfflineFirst(EstimateDocument doc) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await getAllEstimates();
    final index = existing.indexWhere((e) => e.id == doc.id);

    if (index >= 0) {
      existing[index] = doc;
    } else {
      existing.insert(0, doc);
    }

    final encoded = jsonEncode(existing.map((e) => e.toSqliteMap()).toList());
    await prefs.setString(_storageKey, encoded);
    syncPendingToSupabase();
  }

  Future<List<EstimateDocument>> getAllEstimates() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];

    final decoded = jsonDecode(raw) as List<dynamic>;
    final items = decoded
        .map((e) => EstimateDocument.fromSqliteMap(Map<String, dynamic>.from(e as Map)))
        .toList();
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  Future<void> syncPendingToSupabase() async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) return;

      final prefs = await SharedPreferences.getInstance();
      final existing = await getAllEstimates();
      bool changed = false;

      for (int i = 0; i < existing.length; i++) {
        final doc = existing[i];
        if (!doc.isSynced) {
          final syncedDoc = EstimateDocument(
            id: doc.id,
            userId: user.id,
            clientName: doc.clientName,
            clientPhone: doc.clientPhone,
            docType: doc.docType,
            status: doc.status,
            rawVoiceTranscript: doc.rawVoiceTranscript,
            jobSummary: doc.jobSummary,
            lineItems: doc.lineItems,
            taxRate: doc.taxRate,
            followUpDate: doc.followUpDate,
            followUpNote: doc.followUpNote,
            updatedAt: doc.updatedAt,
            isSynced: true,
          );
          await client.from('estimates').upsert(syncedDoc.toSupabaseJson());
          existing[i] = syncedDoc;
          changed = true;
        }
      }

      if (changed) {
        final encoded = jsonEncode(existing.map((e) => e.toSqliteMap()).toList());
        await prefs.setString(_storageKey, encoded);
      }
    } catch (_) {}
  }
}
