import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../models/estimate_model.dart';

class AiParserService {
  Future<EstimateDocument> parseTranscript({
    required String transcript,
    required String userId,
    String? openAiApiKey,
  }) async {
    if (openAiApiKey != null && openAiApiKey.trim().isNotEmpty) {
      try {
        return await _parseWithByokLlm(transcript, userId, openAiApiKey.trim());
      } catch (_) {}
    }
    return _parseOfflineDeterministic(transcript, userId);
  }

  Future<EstimateDocument> _parseWithByokLlm(
    String transcript,
    String userId,
    String apiKey,
  ) async {
    final response = await http.post(
      Uri.parse('https://api.openai.com/v1/chat/completions'),
      headers: {
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': 'gpt-4o-mini',
        'response_format': {'type': 'json_object'},
        'messages': [
          {
            'role': 'system',
            'content':
                'Extract trade job notes into JSON: {"client_name": string, "job_summary": string, "line_items": [{"description": string, "quantity": number, "unit": string, "unit_price": number}], "follow_up_note": string}.'
          },
          {'role': 'user', 'content': transcript}
        ],
      }),
    ).timeout(const Duration(seconds: 12));

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      final content = jsonDecode(decoded['choices'][0]['message']['content']);
      final items = (content['line_items'] as List? ?? [])
          .map((e) => LineItem.fromJson(e as Map<String, dynamic>))
          .toList();

      return EstimateDocument(
        id: const Uuid().v4(),
        userId: userId,
        clientName: content['client_name']?.toString() ?? 'Valued Client',
        rawVoiceTranscript: transcript,
        jobSummary: content['job_summary']?.toString() ?? transcript,
        lineItems: items.isNotEmpty
            ? items
            : [LineItem(description: 'Field Service Estimate', quantity: 1, unitPrice: 0)],
        followUpNote: content['follow_up_note']?.toString(),
        updatedAt: DateTime.now(),
      );
    }
    throw Exception('LLM request failed');
  }

  EstimateDocument _parseOfflineDeterministic(String transcript, String userId) {
    // Strip outer wrapping quotation marks users paste from examples
    final cleanedInput = transcript.replaceAll(RegExp(r'^["\x27]+|["\x27]+$'), '').trim();

    final clientMatch = RegExp(
      r'\b(?:with|for)\s+([a-zA-Z]+(?:\s+[a-zA-Z]+)?)',
      caseSensitive: false,
    ).firstMatch(cleanedInput);

    String clientName = 'Client';
    if (clientMatch != null) {
      final rawName = clientMatch.group(1)!.trim();
      final stopWords = {'the', 'job', 'materials', 'labor', 'parts', 'repair', 'tuesday', 'monday', 'wednesday', 'thursday', 'friday', 'tomorrow', 'next'};
      if (!stopWords.contains(rawName.toLowerCase().split(' ').first)) {
        clientName = rawName
            .split(' ')
            .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
      }
    }
    final quoteMatch = RegExp(
      r'\b(?:quote|total|charge|bill|estimate|flat|package)\s+(?:is\s+|of\s+|for\s+)?\$?\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).allMatches(cleanedInput).toList();

    double explicitTotalQuote = 0.0;
    for (final m in quoteMatch) {
      final numStr = (m.group(1) ?? '').replaceAll(',', '');
      final parsed = double.tryParse(numStr);
      if (parsed != null && parsed > 0) {
        explicitTotalQuote = parsed;
      }
    }

    final followUpMatch = RegExp(r'(follow[\s-]?up[^\.!\?]*)', caseSensitive: false)
        .firstMatch(cleanedInput);
    final followUpNote = followUpMatch?.group(1)?.trim();

    final clauses = cleanedInput
        .split(RegExp(r',|;|\.(?!\d)|\band\b', caseSensitive: false))
        .map((s) => s.replaceAll(RegExp(r'^["\x27\s]+|["\x27\s]+$'), '').trim())
        .where((s) =>
            s.isNotEmpty &&
            !RegExp(r'^(?:follow[\s-]?up|quote|total|charge|bill|estimate)\b', caseSensitive: false)
                .hasMatch(s))
        .toList();

    final List<LineItem> items = [];
    double itemizedSum = 0.0;

    for (final clause in clauses) {
      final itemPriceMatch = RegExp(
        r'\$\s*(\d+(?:,\d{3})*(?:\.\d{1,2})?)|(\d+(?:,\d{3})*(?:\.\d{1,2})?)\s*(?:dollars|bucks)\b',
        caseSensitive: false,
      ).firstMatch(clause);

      double itemTotal = 0.0;
      String cleanClause = clause;
      if (itemPriceMatch != null) {
        final rawVal = (itemPriceMatch.group(1) ?? itemPriceMatch.group(2) ?? '0').replaceAll(',', '');
        itemTotal = double.tryParse(rawVal) ?? 0.0;
        cleanClause = clause.replaceAll(itemPriceMatch.group(0)!, '').trim();
      }

      // Strip leading action verbs ("Replaced 10ft PVC pipe" -> "10ft PVC pipe")
      cleanClause = cleanClause.replaceFirst(
        RegExp(r'^(?:replaced|installed|repaired|fixed|added|used|did)\s+', caseSensitive: false),
        '',
      ).trim();

      final qtyMatch = RegExp(
        r'^(\d+(?:\.\d+)?)\s*(ft|feet|hrs?|hours?|pcs?|ea|units?)?\s+(.*)',
        caseSensitive: false,
      ).firstMatch(cleanClause);

      if (qtyMatch != null) {
        final qty = double.tryParse(qtyMatch.group(1) ?? '1') ?? 1.0;
        final unit = qtyMatch.group(2)?.toLowerCase() ?? 'ea';
        final desc = (qtyMatch.group(3) ?? cleanClause).trim();
        final unitPrice = itemTotal > 0 ? (itemTotal / qty) : 0.0;

        items.add(LineItem(
          description: desc.isNotEmpty ? desc : cleanClause,
          quantity: qty,
          unit: unit,
          unitPrice: unitPrice,
        ));
        itemizedSum += itemTotal;
      } else if (cleanClause.isNotEmpty) {
        items.add(LineItem(
          description: cleanClause,
          quantity: 1,
          unit: 'ea',
          unitPrice: itemTotal,
        ));
        itemizedSum += itemTotal;
      }
    }

    if (explicitTotalQuote > itemizedSum) {
      final remainder = explicitTotalQuote - itemizedSum;
      items.add(LineItem(
        description: itemizedSum > 0 ? 'Labor & Remaining Balance' : 'Quoted Labor & Materials Package',
        quantity: 1,
        unit: 'job',
        unitPrice: remainder,
      ));
    }

    return EstimateDocument(
      id: const Uuid().v4(),
      userId: userId,
      clientName: clientName,
      rawVoiceTranscript: cleanedInput,
      jobSummary: cleanedInput,
      lineItems: items.isNotEmpty
          ? items
          : [LineItem(description: cleanedInput, quantity: 1, unitPrice: explicitTotalQuote)],
      followUpNote: followUpNote,
      updatedAt: DateTime.now(),
    );
  }
}
