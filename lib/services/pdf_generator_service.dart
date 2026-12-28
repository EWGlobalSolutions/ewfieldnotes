import 'dart:typed_data';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/estimate_model.dart';

class PdfGeneratorService {
  final _currency = NumberFormat.simpleCurrency();

  Future<Uint8List> buildEstimatePdfBytes(
    EstimateDocument doc, {
    String businessName = 'EW Field Services',
    String businessContact = 'Licensed & Insured Contractor',
  }) async {
    final pdf = pw.Document();
    final dateStr = DateFormat.yMMMd().format(doc.updatedAt);

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(36),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.all(16),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromHex('#071426'),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          businessName,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          businessContact,
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#38BDF8'),
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          doc.docType.toUpperCase(),
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#F59E0B'),
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          'Date: $dateStr',
                          style: const pw.TextStyle(color: PdfColors.white, fontSize: 10),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 20),
              pw.Text('PREPARED FOR:',
                  style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
              pw.Text(doc.clientName,
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              if (doc.clientPhone != null && doc.clientPhone!.isNotEmpty)
                pw.Text(doc.clientPhone!, style: const pw.TextStyle(fontSize: 11)),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#071426')),
                cellAlignment: pw.Alignment.centerLeft,
                cellPadding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                headers: ['Description', 'Qty', 'Unit', 'Unit Price', 'Amount'],
                data: doc.lineItems.map((item) {
                  return [
                    item.description,
                    item.quantity.toStringAsFixed(item.quantity % 1 == 0 ? 0 : 1),
                    item.unit,
                    item.unitPrice > 0 ? _currency.format(item.unitPrice) : 'Included',
                    item.total > 0 ? _currency.format(item.total) : 'Included',
                  ];
                }).toList(),
              ),
              pw.SizedBox(height: 16),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Container(
                  width: 220,
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey300),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Column(
                    children: [
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Subtotal:'),
                          pw.Text(_currency.format(doc.subtotal)),
                        ],
                      ),
                      if (doc.taxRate > 0) ...[
                        pw.SizedBox(height: 4),
                        pw.Row(
                          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                          children: [
                            pw.Text('Tax:'),
                            pw.Text(_currency.format(doc.taxAmount)),
                          ],
                        ),
                      ],
                      pw.Divider(),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('TOTAL:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                          pw.Text(
                            _currency.format(doc.totalAmount),
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 13,
                              color: PdfColor.fromHex('#059669'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              pw.Spacer(),
              pw.Divider(color: PdfColors.grey300),
              pw.Text(
                'Thank you for your business! Valid for 30 days.',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  Future<void> shareEstimatePdf(
    EstimateDocument doc, {
    String businessName = 'EW Field Services',
    String businessContact = 'Licensed & Insured Contractor',
  }) async {
    final bytes = await buildEstimatePdfBytes(
      doc,
      businessName: businessName,
      businessContact: businessContact,
    );
    final safeName = doc.clientName.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
    await Printing.sharePdf(
      bytes: bytes,
      filename: '${doc.docType}_$safeName.pdf',
    );
  }
}
