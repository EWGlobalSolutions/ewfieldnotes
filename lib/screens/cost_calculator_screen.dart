import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../models/estimate_model.dart';
import '../services/local_sync_service.dart';

class CostCalculatorScreen extends StatefulWidget {
  final BusinessProfile profile;
  final String userId;
  final Future<void> Function(EstimateDocument doc) onSendToQuote;

  const CostCalculatorScreen({
    super.key,
    required this.profile,
    required this.userId,
    required this.onSendToQuote,
  });

  @override
  State<CostCalculatorScreen> createState() => _CostCalculatorScreenState();
}

class _CostCalculatorScreenState extends State<CostCalculatorScreen> {
  final _clientCtrl = TextEditingController();
  final _jobDescCtrl = TextEditingController();
  final _materialsCtrl = TextEditingController(text: '0');
  final _laborHoursCtrl = TextEditingController(text: '2');
  final _hourlyRateCtrl = TextEditingController(text: '85');
  final _markupPctCtrl = TextEditingController(text: '20');
  late final TextEditingController _taxPctCtrl;

  @override
  void initState() {
    super.initState();
    _taxPctCtrl = TextEditingController(
      text: (widget.profile.defaultTaxRate * 100).toStringAsFixed(2),
    );
    for (final c in [
      _materialsCtrl,
      _laborHoursCtrl,
      _hourlyRateCtrl,
      _markupPctCtrl,
      _taxPctCtrl,
    ]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _clientCtrl.dispose();
    _jobDescCtrl.dispose();
    _materialsCtrl.dispose();
    _laborHoursCtrl.dispose();
    _hourlyRateCtrl.dispose();
    _markupPctCtrl.dispose();
    _taxPctCtrl.dispose();
    super.dispose();
  }

  double _val(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(',', '').trim()) ?? 0.0;

  double get _materials => _val(_materialsCtrl);
  double get _laborHours => _val(_laborHoursCtrl);
  double get _hourlyRate => _val(_hourlyRateCtrl);
  double get _laborTotal => _laborHours * _hourlyRate;
  double get _baseCost => _materials + _laborTotal;
  double get _markupPct => _val(_markupPctCtrl);
  double get _markupAmount => _baseCost * (_markupPct / 100.0);
  double get _subtotal => _baseCost + _markupAmount;
  double get _taxRate => _val(_taxPctCtrl) / 100.0;
  double get _taxAmount => _subtotal * _taxRate;
  double get _customerTotal => _subtotal + _taxAmount;

  Future<void> _sendToQuote() async {
    final items = <LineItem>[];

    if (_materials > 0) {
      items.add(LineItem(
        description: 'Materials & Supplies',
        quantity: 1,
        unit: 'lot',
        unitPrice: _materials,
      ));
    }
    if (_laborHours > 0 && _hourlyRate > 0) {
      items.add(LineItem(
        description: 'Labor',
        quantity: _laborHours,
        unit: 'hrs',
        unitPrice: _hourlyRate,
      ));
    }
    if (_markupAmount > 0) {
      items.add(LineItem(
        description: 'Overhead & Profit Markup (${_markupPct.toStringAsFixed(1)}%)',
        quantity: 1,
        unit: 'job',
        unitPrice: _markupAmount,
      ));
    }
    if (items.isEmpty) {
      items.add(LineItem(
        description: 'Field Service Estimate',
        quantity: 1,
        unit: 'job',
        unitPrice: 0,
      ));
    }

    final summary = _jobDescCtrl.text.trim().isNotEmpty
        ? _jobDescCtrl.text.trim()
        : 'Calculated job quote (${_laborHours.toStringAsFixed(1)} hrs labor + materials)';

    final doc = EstimateDocument(
      id: const Uuid().v4(),
      userId: widget.userId,
      clientName: _clientCtrl.text.trim().isEmpty
          ? 'Client'
          : _clientCtrl.text.trim(),
      docType: 'quote',
      status: 'draft',
      rawVoiceTranscript: summary,
      jobSummary: summary,
      lineItems: items,
      taxRate: _taxRate,
      updatedAt: DateTime.now(),
    );

    await widget.onSendToQuote(doc);
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Quote created for ${doc.clientName} (\$${_customerTotal.toStringAsFixed(2)})!',
          ),
        ),
      );
    }
  }

  Widget _numField(String label, TextEditingController ctrl, {String? prefix, String? suffix}) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        prefixText: prefix,
        suffixText: suffix,
        filled: true,
        fillColor: const Color(0xFF071426),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _summaryRow(String label, double amount, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              fontSize: bold ? 16 : 14,
              color: color,
            ),
          ),
          Text(
            '\$${amount.toStringAsFixed(2)}',
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              fontSize: bold ? 18 : 14,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Job Cost & Markup Calculator'),
        backgroundColor: const Color(0xFF071426),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: const Color(0xFF0F213A),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Job Details (Optional)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _clientCtrl,
                    decoration: InputDecoration(
                      labelText: 'Client Name',
                      filled: true,
                      fillColor: const Color(0xFF071426),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _jobDescCtrl,
                    decoration: InputDecoration(
                      labelText: 'Job Description',
                      hintText: 'e.g. Water heater replacement',
                      filled: true,
                      fillColor: const Color(0xFF071426),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFF0F213A),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Costs, Markup & Tax',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 12),
                  _numField('Materials Cost', _materialsCtrl, prefix: '\$ '),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _numField('Labor Hours', _laborHoursCtrl, suffix: ' hrs')),
                      const SizedBox(width: 10),
                      Expanded(child: _numField('Hourly Rate', _hourlyRateCtrl, prefix: '\$ ')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _numField('Markup / Profit', _markupPctCtrl, suffix: ' %')),
                      const SizedBox(width: 10),
                      Expanded(child: _numField('Tax Rate', _taxPctCtrl, suffix: ' %')),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFF0F213A),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _summaryRow('Base Cost (Materials + Labor)', _baseCost),
                  _summaryRow('Markup / Profit (${_markupPct.toStringAsFixed(1)}%)', _markupAmount,
                      color: const Color(0xFFF59E0B)),
                  _summaryRow('Subtotal Before Tax', _subtotal),
                  _summaryRow('Tax (${(_taxRate * 100).toStringAsFixed(2)}%)', _taxAmount),
                  const Divider(height: 20),
                  _summaryRow('Customer Quote Total', _customerTotal,
                      bold: true, color: const Color(0xFF10B981)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _sendToQuote,
            icon: const Icon(Icons.description),
            label: const Text(
              'Send to Quote',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
        ],
      ),
    );
  }
}
