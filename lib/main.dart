import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'models/estimate_model.dart';
import 'services/ai_parser_service.dart';
import 'services/local_sync_service.dart';
import 'services/pdf_generator_service.dart';
import 'screens/cost_calculator_screen.dart';
import 'billing_config.dart';

const String supabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://cxxwgxkwmlwsbyczhqlq.supabase.co',
);
const String supabasePublishableKey = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: 'sb_publishable_ZnDYqe_QJ_gJvf0w-HLsYw_e5Ua5JxT',
);

bool get isSupabaseConfigured =>
    supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (isSupabaseConfigured) {
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabasePublishableKey,
    );
  }

  runApp(const FieldNotesApp());
}

class FieldNotesApp extends StatelessWidget {
  const FieldNotesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FieldNotes AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF071426),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF38BDF8),
          secondary: Color(0xFF10B981),
          tertiary: Color(0xFFF59E0B),
          surface: Color(0xFF0F213A),
        ),
        useMaterial3: true,
      ),
      home: const JobSiteHomeScreen(),
    );
  }
}

class JobSiteHomeScreen extends StatefulWidget {
  const JobSiteHomeScreen({super.key});

  @override
  State<JobSiteHomeScreen> createState() => _JobSiteHomeScreenState();
}

class _JobSiteHomeScreenState extends State<JobSiteHomeScreen> {
  final SpeechToText _speech = SpeechToText();
  final AiParserService _parser = AiParserService();
  final LocalSyncService _syncService = LocalSyncService();
  final PdfGeneratorService _pdfService = PdfGeneratorService();
  final TextEditingController _noteController = TextEditingController();

  bool _isListening = false;
  List<EstimateDocument> _estimates = [];
  BusinessProfile _profile = BusinessProfile();

  @override
  void initState() {
    super.initState();
    _initData();
  }

bool get _isLoggedIn =>
      isSupabaseConfigured && Supabase.instance.client.auth.currentUser != null;

  String get _currentUserId =>
      _isLoggedIn ? Supabase.instance.client.auth.currentUser!.id : 'local_user';

  Future<void> _initData() async {
    try {
      // 1. Load saved local profile & estimates
      final savedProfile = await _syncService.getBusinessProfile();
      final savedEstimates = await _syncService.getAllEstimates();
      String verifiedTier = savedProfile.tier;

      // 2. If signed in, fetch the authoritative tier from Supabase public.profiles
      if (_isLoggedIn) {
        final supabase = Supabase.instance.client;
        final user = supabase.auth.currentUser!;

        final row = await supabase
            .from('profiles')
            .select('tier')
            .eq('id', user.id)
            .maybeSingle();

        if (row != null && row['tier'] != null) {
          verifiedTier = row['tier'] as String;
        } else {
          await supabase.from('profiles').upsert({
            'id': user.id,
            'business_email': user.email?.toLowerCase(),
            'tier': 'free',
          });
          verifiedTier = 'free';
        }
      }

      if (!mounted) return;

      setState(() {
        _estimates = savedEstimates;
        _profile = BusinessProfile(
          businessName: savedProfile.businessName,
          businessContact: savedProfile.businessContact,
          defaultTaxRate: savedProfile.defaultTaxRate,
          tier: verifiedTier,
          openAiApiKey: savedProfile.openAiApiKey,
        );
      });

      // 3. Show confirmation snackbar if returning from Stripe checkout
      final uri = Uri.base;
      if (uri.queryParameters['success'] == 'true') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              verifiedTier == 'free'
                  ? 'Payment received! Syncing your account�refresh in a moment.'
                  : 'Welcome to FieldNotes AI ${verifiedTier.toUpperCase()}!',
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error loading profile tier: $e');
    }
  }
 
  Future<void> _toggleVoiceCapture() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }

    final available = await _speech.initialize();
    if (!available) return;

    setState(() => _isListening = true);
    await _speech.listen(
      onResult: (result) {
        setState(() => _noteController.text = result.recognizedWords);
      },
    );
  }

  Future<void> _generateEstimateFromNote() async {
    final text = _noteController.text.trim();
    if (text.isEmpty) return;

    if (_profile.tier == 'free') {
      final monthlyCount = await _syncService.getCurrentMonthQuoteCount();
      if (monthlyCount >= 5) {
        if (mounted) _showPaywallDialog();
        return;
      }
    }

    final parsed = await _parser.parseTranscript(
      transcript: text,
      userId: _currentUserId,
      openAiApiKey: _profile.openAiApiKey,
    );

    final docWithTax = EstimateDocument(
      id: parsed.id,
      userId: parsed.userId,
      clientName: parsed.clientName,
      clientPhone: parsed.clientPhone,
      docType: parsed.docType,
      status: parsed.status,
      rawVoiceTranscript: parsed.rawVoiceTranscript,
      jobSummary: parsed.jobSummary,
      lineItems: parsed.lineItems,
      taxRate: _profile.defaultTaxRate,
      followUpDate: parsed.followUpDate,
      followUpNote: parsed.followUpNote,
      updatedAt: parsed.updatedAt,
    );

    await _syncService.saveEstimateOfflineFirst(docWithTax);
    _noteController.clear();
    await _initData();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${docWithTax.docType} for ${docWithTax.clientName}!')),
      );
    }
  }

void _showPaywallDialog() {
    if (!_isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please sign in first (Settings) so your upgrade attaches to your account.',
          ),
        ),
      );
      return;
    }
    final user = Supabase.instance.client.auth.currentUser!;
    final proUrl = BillingConfig.checkoutUri(
      BillingConfig.proMonthlyUrl,
      userId: user.id,
      email: user.email,
    );
    final lifetimeUrl = BillingConfig.checkoutUri(
      BillingConfig.lifetimeUrl,
      userId: user.id,
      email: user.email,
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F213A),
        title: const Text('Upgrade FieldNotes AI'),
        content: const Text(
          r'Free tier limit reached (5/5 quotes). Upgrade to Pro ($9.99/mo) or Lifetime ($149 one-time) for unlimited quotes, custom branding, and automated follow-ups.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Later'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF38BDF8),
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              await launchUrl(proUrl, mode: LaunchMode.externalApplication);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text(r'Pro ($9.99/mo)'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              await launchUrl(lifetimeUrl, mode: LaunchMode.externalApplication);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text(r'Lifetime ($149)'),
          ),
        ],
      ),
    );
  }

  Future<void> _openEditor(EstimateDocument doc) async {
    final updated = await Navigator.push<EstimateDocument>(
      context,
      MaterialPageRoute(
        builder: (_) => EstimateEditorScreen(document: doc, profile: _profile),
      ),
    );
    if (updated != null) {
      await _syncService.saveEstimateOfflineFirst(updated);
      await _initData();
    }
  }
void _showHelpDialog() {
    final examples = [
      (
        label: 'Itemized Quote (Best for Offline)',
        text: '10 ft PVC pipe \$50, 2 brass fittings \$30, 2 hrs labor \$170, for Sarah Miller, follow up Tuesday.',
      ),
      (
        label: 'Flat-Rate Package Quote',
        text: 'Replaced kitchen faucet, tested for leaks, for John Doe, quote \$275, follow up Friday.',
      ),
      (
        label: 'Simple Invoice / Labor Only',
        text: '3 hrs electrical troubleshooting \$300, for Oak Street Cafe.',
      ),
    ];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F213A),
        title: const Text('How the Quote Engine Works'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Offline Mode (No API Key)',
                style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)),
              ),
              const SizedBox(height: 6),
              const Text(
                '• Separate each line item with a comma (,).\n'
                '• Put the item total price after it (e.g., "10 ft pipe \$50" = \$5/ft).\n'
                '• Add "for [Client Name]" to set the client.\n'
                '• Add "quote \$TOTAL" at the end to include a lump-sum balance.\n'
                '• Add "follow up [day/note]" to attach a reminder.\n'
                '• Tip: To switch Quote ↔ Invoice, tap any saved item to edit it.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 12),
              const Text(
                'Smart AI Mode (BYOK OpenAI Key)',
                style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF10B981)),
              ),
              const SizedBox(height: 4),
              const Text(
                'Add an OpenAI API Key in Settings (gear icon) to speak or type free-form notes naturally—no comma formatting required.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
              const Divider(height: 24),
              const Text(
                'Tap an example to try it:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              for (final ex in examples) ...[
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onPressed: () {
                    _noteController.text = ex.text;
                    Navigator.pop(ctx);
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ex.label,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        ex.text,
                        style: const TextStyle(fontSize: 11, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
  Future<void> _openCalculator() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CostCalculatorScreen(
          profile: _profile,
          userId: _currentUserId,
          onSendToQuote: (doc) async {
            await _syncService.saveEstimateOfflineFirst(doc);
            await _initData();
          },
        ),
      ),
    );
  }
  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsAndAuthScreen(
          profile: _profile,
          onSaved: _initData,
        ),
      ),
    );
    await _initData();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_profile.businessName),
        backgroundColor: const Color(0xFF071426),
        actions: [
          Chip(
            label: Text(
              _isLoggedIn ? 'Cloud Synced' : 'Offline Mode',
              style: const TextStyle(fontSize: 11),
            ),
            backgroundColor: _isLoggedIn
                ? const Color(0xFF10B981).withValues(alpha: 0.2)
                : const Color(0xFF38BDF8).withValues(alpha: 0.2),
          ),
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'How It Works & Examples',
            onPressed: _showHelpDialog,
          ),IconButton(
            icon: const Icon(Icons.calculate_outlined),
            tooltip: 'Job Cost & Markup Calculator',
            onPressed: _openCalculator,
          ),IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Account & Business Settings',
            onPressed: _openSettings,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: const Color(0xFF0F213A),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    TextField(
                      controller: _noteController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText:
                            r'Tap mic or type: Replaced 10ft PVC pipe, 2 brass fittings, 2 hrs labor. Quote $350 for Sarah, follow up Tuesday.',
                        border: InputBorder.none,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _toggleVoiceCapture,
                          icon: Icon(_isListening ? Icons.stop : Icons.mic),
                          label: Text(_isListening ? 'Stop' : 'Voice Note'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                _isListening ? Colors.redAccent : const Color(0xFF38BDF8),
                            foregroundColor: Colors.black,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _generateEstimateFromNote,
                            icon: const Icon(Icons.bolt),
                            label: const Text('Generate Quote'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.black,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Recent Quotes & Invoices (${_estimates.length} saved � ${_profile.tier.toUpperCase()} tier)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: _estimates.length,
                itemBuilder: (context, index) {
                  final item = _estimates[index];
                  return Card(
                    color: const Color(0xFF0F213A),
                    child: ListTile(
                      onTap: () => _openEditor(item),
                      title: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: item.docType == 'invoice'
                                  ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                  : const Color(0xFFF59E0B).withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              item.docType.toUpperCase(),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: item.docType == 'invoice'
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFF59E0B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${item.clientName} � \$${item.totalAmount.toStringAsFixed(2)}',
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.jobSummary, maxLines: 1, overflow: TextOverflow.ellipsis),
                          if (item.followUpNote != null && item.followUpNote!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Reminder: ${item.followUpNote}',
                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.share, color: Color(0xFFF59E0B)),
                        tooltip: 'Export & Share PDF',
                        onPressed: () => _pdfService.shareEstimatePdf(
                          item,
                          businessName: _profile.businessName,
                          businessContact: _profile.businessContact,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsAndAuthScreen extends StatefulWidget {
  final BusinessProfile profile;
  final Future<void> Function() onSaved;

  const SettingsAndAuthScreen({
    super.key,
    required this.profile,
    required this.onSaved,
  });

  @override
  State<SettingsAndAuthScreen> createState() => _SettingsAndAuthScreenState();
}

class _SettingsAndAuthScreenState extends State<SettingsAndAuthScreen> {
  final LocalSyncService _syncService = LocalSyncService();
  late TextEditingController _bizNameCtrl;
  late TextEditingController _bizContactCtrl;
  late TextEditingController _taxCtrl;
  late TextEditingController _apiKeyCtrl;
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  String _statusMsg = '';

  @override
  void initState() {
    super.initState();
    _bizNameCtrl = TextEditingController(text: widget.profile.businessName);
    _bizContactCtrl = TextEditingController(text: widget.profile.businessContact);
    _taxCtrl = TextEditingController(text: (widget.profile.defaultTaxRate * 100).toStringAsFixed(2));
    _apiKeyCtrl = TextEditingController(text: widget.profile.openAiApiKey);
  }

  Future<void> _saveSettings() async {
    final taxPct = double.tryParse(_taxCtrl.text) ?? 0.0;
    final updated = BusinessProfile(
      businessName: _bizNameCtrl.text.trim().isEmpty ? 'EW Field Services' : _bizNameCtrl.text.trim(),
      businessContact: _bizContactCtrl.text.trim(),
      defaultTaxRate: taxPct / 100.0,
      tier: widget.profile.tier,
      openAiApiKey: _apiKeyCtrl.text.trim(),
    );
    await _syncService.saveBusinessProfile(updated);
    await widget.onSaved();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Business settings saved!')),
      );
    }
  }

  Future<void> _signInOrUp(bool isSignUp) async {
    if (!isSupabaseConfigured) {
      setState(() => _statusMsg = 'Supabase keys missing.');
      return;
    }
    try {
      final auth = Supabase.instance.client.auth;
      if (isSignUp) {
        await auth.signUp(email: _emailCtrl.text.trim(), password: _passCtrl.text.trim());
        setState(() => _statusMsg = 'Account created! Check email if confirmation is enabled.');
      } else {
        await auth.signInWithPassword(email: _emailCtrl.text.trim(), password: _passCtrl.text.trim());
        await _syncService.syncPendingToSupabase();
        setState(() => _statusMsg = 'Signed in & synced to Supabase!');
      }
      await widget.onSaved();
    } catch (e) {
      setState(() => _statusMsg = 'Auth error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = isSupabaseConfigured ? Supabase.instance.client.auth.currentUser : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Business Profile & Cloud Sync'),
        backgroundColor: const Color(0xFF071426),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('PDF Branding & Defaults', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(controller: _bizNameCtrl, decoration: const InputDecoration(labelText: 'Business Name')),
          TextField(controller: _bizContactCtrl, decoration: const InputDecoration(labelText: 'Phone / License / Tagline')),
          TextField(
            controller: _taxCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Default Tax Rate (%) e.g. 7.75'),
          ),
          TextField(
            controller: _apiKeyCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Optional BYOK OpenAI API Key (for smart LLM parsing)'),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.black),
            onPressed: _saveSettings,
            child: const Text('Save Business Settings'),
          ),
          const Divider(height: 32),
          const Text('Supabase Cloud Sync Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          if (user != null) ...[
            Text('Signed in as: ${user.email}', style: const TextStyle(color: Color(0xFF10B981))),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () async {
                await Supabase.instance.client.auth.signOut();
                setState(() => _statusMsg = 'Signed out.');
                await widget.onSaved();
              },
              child: const Text('Sign Out'),
            ),
          ] else ...[
            TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
            TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => _signInOrUp(false),
                    child: const Text('Sign In'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _signInOrUp(true),
                    child: const Text('Create Account'),
                  ),
                ),
              ],
            ),
          ],
          if (_statusMsg.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_statusMsg, style: const TextStyle(color: Color(0xFF38BDF8))),
          ],
        ],
      ),
    );
  }
}

class EstimateEditorScreen extends StatefulWidget {
  final EstimateDocument document;
  final BusinessProfile profile;
  const EstimateEditorScreen({super.key, required this.document, required this.profile});

  @override
  State<EstimateEditorScreen> createState() => _EstimateEditorScreenState();
}

class _EstimateEditorScreenState extends State<EstimateEditorScreen> {
  late TextEditingController _clientController;
  late TextEditingController _followUpController;
  late String _docType;
  late List<LineItem> _items;
  final PdfGeneratorService _pdfService = PdfGeneratorService();

  @override
  void initState() {
    super.initState();
    _clientController = TextEditingController(text: widget.document.clientName);
    _followUpController = TextEditingController(text: widget.document.followUpNote ?? '');
    _docType = widget.document.docType;
    _items = List<LineItem>.from(widget.document.lineItems);
  }

  EstimateDocument _buildUpdatedDoc() {
    return EstimateDocument(
      id: widget.document.id,
      userId: widget.document.userId,
      clientName: _clientController.text.trim().isEmpty ? 'Client' : _clientController.text.trim(),
      clientPhone: widget.document.clientPhone,
      docType: _docType,
      status: widget.document.status,
      rawVoiceTranscript: widget.document.rawVoiceTranscript,
      jobSummary: widget.document.jobSummary,
      lineItems: _items,
      taxRate: widget.document.taxRate,
      followUpDate: widget.document.followUpDate,
      followUpNote: _followUpController.text.trim().isEmpty ? null : _followUpController.text.trim(),
      updatedAt: DateTime.now(),
      isSynced: false,
    );
  }

  Future<void> _editOrAddItem({int? index}) async {
    final existing = index != null ? _items[index] : null;
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final qtyCtrl = TextEditingController(text: (existing?.quantity ?? 1).toString());
    final unitCtrl = TextEditingController(text: existing?.unit ?? 'ea');
    final priceCtrl = TextEditingController(text: (existing?.unitPrice ?? 0).toString());

    final saved = await showDialog<LineItem>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F213A),
        title: Text(index == null ? 'Add Line Item' : 'Edit Line Item'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description')),
              TextField(
                controller: qtyCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Quantity'),
              ),
              TextField(controller: unitCtrl, decoration: const InputDecoration(labelText: 'Unit (ft, hrs, ea)')),
              TextField(
                controller: priceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: r'Unit Price ($)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(
                ctx,
                LineItem(
                  description: descCtrl.text.trim().isEmpty ? 'Item' : descCtrl.text.trim(),
                  quantity: double.tryParse(qtyCtrl.text) ?? 1.0,
                  unit: unitCtrl.text.trim().isEmpty ? 'ea' : unitCtrl.text.trim(),
                  unitPrice: double.tryParse(priceCtrl.text) ?? 0.0,
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != null) {
      setState(() {
        if (index == null) {
          _items.add(saved);
        } else {
          _items[index] = saved;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentDoc = _buildUpdatedDoc();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Quote / Invoice'),
        backgroundColor: const Color(0xFF071426),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf, color: Color(0xFFF59E0B)),
            tooltip: 'Export PDF',
            onPressed: () => _pdfService.shareEstimatePdf(
              currentDoc,
              businessName: widget.profile.businessName,
              businessContact: widget.profile.businessContact,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.check, color: Color(0xFF10B981)),
            tooltip: 'Save Changes',
            onPressed: () => Navigator.pop(context, currentDoc),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _clientController,
                    decoration: const InputDecoration(labelText: 'Client Name'),
                  ),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: _docType,
                  dropdownColor: const Color(0xFF0F213A),
                  items: const [
                    DropdownMenuItem(value: 'quote', child: Text('QUOTE')),
                    DropdownMenuItem(value: 'invoice', child: Text('INVOICE')),
                  ],
                  onChanged: (val) => setState(() => _docType = val ?? 'quote'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _followUpController,
              decoration: const InputDecoration(labelText: 'Follow-Up Reminder Note'),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Line Items', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextButton.icon(
                  onPressed: () => _editOrAddItem(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Item'),
                ),
              ],
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _items.length,
                itemBuilder: (ctx, i) {
                  final item = _items[i];
                  return Card(
                    color: const Color(0xFF0F213A),
                    child: ListTile(
                      onTap: () => _editOrAddItem(index: i),
                      title: Text(item.description),
                      subtitle: Text('${item.quantity} ${item.unit} � \$${item.unitPrice.toStringAsFixed(2)}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('\$${item.total.toStringAsFixed(2)}',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                            onPressed: () => setState(() => _items.removeAt(i)),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F213A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(
                    '\$${currentDoc.totalAmount.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 20,
                      color: Color(0xFF10B981),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
