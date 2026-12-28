import 'dart:convert';

class LineItem {
  final String description;
  final double quantity;
  final String unit;
  final double unitPrice;

  LineItem({
    required this.description,
    required this.quantity,
    this.unit = 'ea',
    required this.unitPrice,
  });

  double get total => quantity * unitPrice;

  Map<String, dynamic> toJson() => {
        'description': description,
        'quantity': quantity,
        'unit': unit,
        'unit_price': unitPrice,
      };

  factory LineItem.fromJson(Map<String, dynamic> json) => LineItem(
        description: json['description']?.toString() ?? 'Service / Material',
        quantity: (json['quantity'] as num?)?.toDouble() ?? 1.0,
        unit: json['unit']?.toString() ?? 'ea',
        unitPrice: (json['unit_price'] as num?)?.toDouble() ?? 0.0,
      );
}

class EstimateDocument {
  final String id;
  final String userId;
  final String clientName;
  final String? clientPhone;
  final String docType; // 'quote' or 'invoice'
  final String status; // 'draft', 'sent', 'paid'
  final String rawVoiceTranscript;
  final String jobSummary;
  final List<LineItem> lineItems;
  final double taxRate;
  final String? followUpDate;
  final String? followUpNote;
  final DateTime updatedAt;
  final bool isSynced;

  EstimateDocument({
    required this.id,
    required this.userId,
    required this.clientName,
    this.clientPhone,
    this.docType = 'quote',
    this.status = 'draft',
    required this.rawVoiceTranscript,
    required this.jobSummary,
    required this.lineItems,
    this.taxRate = 0.0,
    this.followUpDate,
    this.followUpNote,
    required this.updatedAt,
    this.isSynced = false,
  });

  double get subtotal => lineItems.fold(0.0, (sum, item) => sum + item.total);
  double get taxAmount => subtotal * taxRate;
  double get totalAmount => subtotal + taxAmount;

  Map<String, dynamic> toSqliteMap() => {
        'id': id,
        'user_id': userId,
        'client_name': clientName,
        'client_phone': clientPhone,
        'doc_type': docType,
        'status': status,
        'raw_voice_transcript': rawVoiceTranscript,
        'job_summary': jobSummary,
        'line_items_json': jsonEncode(lineItems.map((e) => e.toJson()).toList()),
        'tax_rate': taxRate,
        'follow_up_date': followUpDate,
        'follow_up_note': followUpNote,
        'updated_at': updatedAt.toIso8601String(),
        'is_synced': isSynced ? 1 : 0,
      };

  factory EstimateDocument.fromSqliteMap(Map<String, dynamic> map) {
    final rawItems = jsonDecode(map['line_items_json'] as String? ?? '[]') as List;
    return EstimateDocument(
      id: map['id'] as String,
      userId: map['user_id'] as String,
      clientName: map['client_name'] as String,
      clientPhone: map['client_phone'] as String?,
      docType: map['doc_type'] as String? ?? 'quote',
      status: map['status'] as String? ?? 'draft',
      rawVoiceTranscript: map['raw_voice_transcript'] as String? ?? '',
      jobSummary: map['job_summary'] as String? ?? '',
      lineItems: rawItems.map((e) => LineItem.fromJson(e as Map<String, dynamic>)).toList(),
      taxRate: (map['tax_rate'] as num?)?.toDouble() ?? 0.0,
      followUpDate: map['follow_up_date'] as String?,
      followUpNote: map['follow_up_note'] as String?,
      updatedAt: DateTime.parse(map['updated_at'] as String),
      isSynced: (map['is_synced'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toSupabaseJson() => {
        'id': id,
        'user_id': userId,
        'client_name_snapshot': clientName,
        'doc_type': docType,
        'status': status,
        'raw_voice_transcript': rawVoiceTranscript,
        'job_summary': jobSummary,
        'line_items': lineItems.map((e) => e.toJson()).toList(),
        'subtotal': subtotal,
        'tax_amount': taxAmount,
        'total_amount': totalAmount,
        'follow_up_date': followUpDate,
        'follow_up_note': followUpNote,
        'updated_at': updatedAt.toIso8601String(),
      };
}
