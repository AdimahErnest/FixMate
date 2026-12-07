import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_state.dart';

class BusinessVerificationAdminPage extends StatefulWidget {
  const BusinessVerificationAdminPage({super.key});

  @override
  State<BusinessVerificationAdminPage> createState() =>
      _BusinessVerificationAdminPageState();
}

class _BusinessVerificationAdminPageState
    extends State<BusinessVerificationAdminPage> {
  List<Map<String, dynamic>> applications = [];
  List<Map<String, dynamic>> auditEvents = [];
  bool loading = true;
  String? error;
  final Set<String> busy = {};

  String documentLabel(Map<String, dynamic> document) {
    final t = context.read<AppState>().tr;
    final type = document['document_type'] as String? ?? 'Document';
    final serviceName = document['service_name'] as String?;
    if (type == 'technician_license' && serviceName != null) {
      return t(
        'Certificate or license: {service}',
        params: {'service': serviceName},
      );
    }
    final label = switch (type) {
      'criminal_record' => 'Criminal record document',
      'government_id_front' => 'Government ID card (front)',
      'government_id_back' => 'Government ID card (back)',
      'government_id_holding' => 'Photo holding government ID',
      'location_plan' => 'Location plan',
      'registration_certificate' => 'Certificate of registration',
      'tax_identification' => 'Tax identification document',
      _ => type.replaceAll('_', ' '),
    };
    return t(label);
  }

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final appState = context.read<AppState>();
      final result = await appState.adminLoadBusinessVerifications();
      final audit = await appState.adminLoadBusinessVerificationAudit();
      if (!mounted) return;
      setState(() {
        applications = result;
        auditEvents = audit;
        loading = false;
      });
    } catch (e) {
      debugPrint('Load business verification review failed: $e');
      if (!mounted) return;
      setState(() {
        error = 'Something went wrong. Please try again.';
        loading = false;
      });
    }
  }

  Future<void> openDocument(String path) async {
    try {
      final url = await context
          .read<AppState>()
          .adminCreateVerificationDocumentUrl(path);
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        _message('Could not open this private document.');
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Open verification document failed: $e');
        _message('Could not open this private document.');
      }
    }
  }

  Future<String?> askForRejectionNote() async {
    final t = context.read<AppState>().tr;
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Request changes')),
        content: TextField(
          controller: controller,
          maxLines: 3,
          maxLength: 500,
          decoration: InputDecoration(
            labelText: t('Explain what needs correction'),
            helperText: t(
              'Name each document and describe the correction needed.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(t('Send request')),
          ),
        ],
      ),
    );
    controller.dispose();
    return note;
  }

  Future<void> review(String userId, String decision, {String? note}) async {
    setState(() => busy.add(userId));
    try {
      await context.read<AppState>().adminReviewBusinessVerification(
        userId,
        decision,
        note: note,
      );
      await refresh();
      if (mounted) {
        _message(
          decision == 'approved'
              ? 'Business documents approved.'
              : 'Changes requested.',
        );
      }
    } catch (e) {
      debugPrint('Review business verification failed: $e');
      if (mounted) _message('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => busy.remove(userId));
    }
  }

  void _message(String text) {
    final translated = context.read<AppState>().tr(text);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(translated)));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<AppState>().tr;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('Business document reviews')),
        actions: [
          IconButton(
            onPressed: loading ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t(error!), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: refresh, child: Text(t('Retry'))),
                  ],
                ),
              ),
            )
          : applications.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(child: Text(t('No business documents need review.'))),
                _auditLog(),
              ],
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Identity and criminal-record documents are private. Review them only for verification and do not share or download them unnecessarily.',
                    ),
                  ),
                ),
                for (final application in applications)
                  _applicationCard(application),
                _auditLog(),
              ],
            ),
    );
  }

  Widget _auditLog() => Card(
    margin: const EdgeInsets.symmetric(vertical: 12),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.read<AppState>().tr('Recent verification audit'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (auditEvents.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                context.read<AppState>().tr(
                  'No verification audit events yet.',
                ),
              ),
            )
          else
            for (final event in auditEvents)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  '${event['event_type']}${event['document_key'] is String ? ' · ${event['document_key']}' : ''}',
                ),
                subtitle: Text(
                  '${event['target_name'] ?? 'Business account'}'
                  ' · ${event['actor_name'] ?? 'System'}'
                  ' · ${event['created_at'] ?? ''}',
                ),
              ),
        ],
      ),
    ),
  );

  Widget _applicationCard(Map<String, dynamic> application) {
    final t = context.read<AppState>().tr;
    final userId = application['user_id'] as String;
    final isBusy = busy.contains(userId);
    final isSubmitted = application['status'] == 'submitted';
    final documents = (application['documents'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              application['full_name'] as String? ?? t('Business account'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              '${application['role'] ?? ''} · ${application['email'] ?? ''}',
            ),
            Text(
              '${t('Status')}: ${t(application['status'] as String? ?? 'submitted')}'
              '${application['submitted_at'] is String ? ' · ${t('Submitted')} ${application['submitted_at']}' : ''}',
            ),
            if (application['tax_identification_number'] is String) ...[
              const SizedBox(height: 4),
              Text(
                t(
                  'Tax identification number: {number}',
                  params: {
                    'number': '${application['tax_identification_number']}',
                  },
                ),
              ),
            ],
            if (application['review_note'] is String) ...[
              const SizedBox(height: 4),
              Text(
                t(
                  'Previous note: {note}',
                  params: {'note': '${application['review_note']}'},
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (!isSubmitted)
              Text(
                t(
                  'Waiting for the provider to resubmit corrected documents. Review actions are disabled until then.',
                ),
              ),
            for (final document in documents)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(documentLabel(document)),
                trailing: IconButton(
                  tooltip: t('Open secure document'),
                  onPressed: () =>
                      openDocument(document['storage_path'] as String),
                  icon: const Icon(Icons.open_in_new),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: isBusy || !isSubmitted
                      ? null
                      : () async {
                          final note = await askForRejectionNote();
                          if (note == null || note.isEmpty || !mounted) return;
                          await review(userId, 'rejected', note: note);
                        },
                  child: Text(t('Request changes')),
                ),
                FilledButton(
                  onPressed: isBusy || !isSubmitted
                      ? null
                      : () => review(userId, 'approved'),
                  child: isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(t('Approve documents')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
