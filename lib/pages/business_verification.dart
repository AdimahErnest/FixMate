import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import 'navigation.dart';
import 'login.dart';

class BusinessVerificationPage extends StatefulWidget {
  final bool allowSkip;

  const BusinessVerificationPage({super.key, this.allowSkip = false});

  @override
  State<BusinessVerificationPage> createState() =>
      _BusinessVerificationPageState();
}

class _BusinessVerificationPageState extends State<BusinessVerificationPage> {
  final Map<String, VerificationDocumentFile> selectedFiles = {};
  final Map<String, VerificationUploadState> uploadStates = {};
  final taxIdentificationController = TextEditingController();
  bool submitting = false;

  @override
  void dispose() {
    taxIdentificationController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final existing = context.read<AppState>().businessTaxIdentificationNumber;
    if (existing != null && taxIdentificationController.text.isEmpty) {
      taxIdentificationController.text = existing;
    }
  }

  List<_DocumentRequirement> requirements(AppState state) {
    if (state.userRole == 'Supplier') {
      return const [
        _DocumentRequirement(
          key: 'registration_certificate',
          type: 'registration_certificate',
          title: 'Certificate of registration',
        ),
        _DocumentRequirement(
          key: 'location_plan',
          type: 'location_plan',
          title: 'Business location plan',
        ),
      ];
    }
    return [
      for (final service in state.verificationRequiredServices)
        _DocumentRequirement(
          key: 'technician_license|$service',
          type: 'technician_license',
          title: 'Certificate or license: $service',
          serviceName: service,
        ),
      const _DocumentRequirement(
        key: 'criminal_record',
        type: 'criminal_record',
        title: 'Criminal record document',
      ),
      const _DocumentRequirement(
        key: 'government_id_front',
        type: 'government_id_front',
        title: 'Government ID card (front)',
      ),
      const _DocumentRequirement(
        key: 'government_id_back',
        type: 'government_id_back',
        title: 'Government ID card (back)',
      ),
      const _DocumentRequirement(
        key: 'government_id_holding',
        type: 'government_id_holding',
        title: 'Photo of you holding your government ID',
      ),
      const _DocumentRequirement(
        key: 'location_plan',
        type: 'location_plan',
        title: 'Location plan',
      ),
    ];
  }

  Future<void> chooseFile(_DocumentRequirement requirement) async {
    final t = context.read<AppState>().tr;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (!mounted || file == null) return;
      final size = await file.length();
      if (size == null) {
        _showMessage(t('Could not determine the selected file size.'));
        return;
      }
      if (size > 15 * 1024 * 1024) {
        _showMessage(t('Each verification file must be 15 MB or smaller.'));
        return;
      }
      final bytes = await file.readAsBytes();
      verificationDocumentMimeType(fileName: file.name, bytes: bytes);
      setState(() {
        selectedFiles[requirement.key] = VerificationDocumentFile(
          documentKey: requirement.key,
          documentType: requirement.type,
          serviceName: requirement.serviceName,
          fileName: file.name,
          bytes: bytes,
        );
        uploadStates.remove(requirement.key);
      });
    } catch (error) {
      debugPrint('Select verification document failed: $error');
      _showMessage(t('Could not select the file.'));
    }
  }

  Future<void> submit(AppState state) async {
    final t = state.tr;
    final required = requirements(state);
    if (required.isEmpty) {
      _showMessage(
        t(
          'Your registered services could not be loaded. Please contact support.',
        ),
      );
      return;
    }
    final taxIdentificationNumber = taxIdentificationController.text.trim();
    if (state.userRole == 'Supplier' && taxIdentificationNumber.isEmpty) {
      _showMessage(t('Enter your company tax identification number.'));
      return;
    }
    final missing = required
        .where(
          (document) =>
              !state.businessVerificationDocuments.containsKey(document.key) &&
              !selectedFiles.containsKey(document.key),
        )
        .toList();
    if (missing.isNotEmpty) {
      _showMessage(t('Please provide every required document.'));
      return;
    }

    setState(() => submitting = true);
    final success = await state.submitBusinessVerification(
      selectedFiles.values.toList(),
      taxIdentificationNumber: state.userRole == 'Supplier'
          ? taxIdentificationNumber
          : null,
      onUploadStateChanged: (documentKey, uploadState) {
        if (!mounted) return;
        setState(() {
          uploadStates[documentKey] = uploadState;
          if (uploadState == VerificationUploadState.uploaded) {
            selectedFiles.remove(documentKey);
          }
        });
      },
    );
    if (!mounted) return;
    setState(() => submitting = false);
    if (!success) {
      _showMessage(state.trError(state.authError));
      return;
    }
    if (state.userRole == 'Supplier') {
      _showMessage(
        t('Documents submitted. Admin review may take up to 24 hours.'),
      );
    } else {
      _showMessage(
        t(
          'Documents submitted. Your blue verified badge appears after approval and an active subscription.',
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const MainNavigation()),
      );
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> signOut(AppState state) async {
    await state.signOutSupabase();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isSupplier = state.userRole == 'Supplier';
    final status = state.businessVerificationStatus;
    final isPending = status == 'submitted';
    final isApproved = status == 'approved';
    final canUpload = !isPending && !isApproved;
    final docs = requirements(state);
    final t = state.tr;

    return PopScope(
      canPop: widget.allowSkip || isApproved,
      child: Scaffold(
        appBar: AppBar(
          title: Text(t(isSupplier ? 'Company verification' : 'Get verified')),
          automaticallyImplyLeading: widget.allowSkip || isApproved,
          actions: [
            IconButton(
              tooltip: t('Sign out'),
              onPressed: () => signOut(state),
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: state.businessVerificationLoading
            ? const Center(child: CircularProgressIndicator())
            : state.businessVerificationLoadFailed
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(t('Could not load your verification status.')),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: state.loadBusinessVerification,
                        child: Text(t('Retry')),
                      ),
                      if (widget.allowSkip && state.userRole == 'Technician')
                        TextButton(
                          onPressed: () => Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const MainNavigation(),
                            ),
                          ),
                          child: Text(t('Skip for now')),
                        ),
                    ],
                  ),
                ),
              )
            : isPending
            ? _statusPanel(
                icon: Icons.hourglass_top,
                title: t('Documents under review'),
                message: isSupplier
                    ? t(
                        'Your documents were submitted. Please allow up to 24 hours for admin review. You can use the app after your company is approved.',
                      )
                    : t(
                        'Your documents are being reviewed. You can use the app, but the verified badge appears only after approval and an active subscription.',
                      ),
                action: isSupplier
                    ? OutlinedButton(
                        onPressed: state.loadBusinessVerification,
                        child: Text(t('Check review status')),
                      )
                    : null,
              )
            : isApproved
            ? _statusPanel(
                icon: Icons.verified,
                title: t('Documents approved'),
                message: state.hasActiveBusinessSubscription
                    ? t('Your business is verified.')
                    : t(
                        'Your documents are approved. Subscribe to display your verified blue badge.',
                      ),
                action: isSupplier
                    ? FilledButton(
                        onPressed: () => Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const MainNavigation(),
                          ),
                        ),
                        child: Text(t('Continue into FixMate')),
                      )
                    : null,
              )
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    t(
                      isSupplier
                          ? 'Submit your company documents to access supplier features. Admin review takes up to 24 hours.'
                          : 'Documents are optional for now. Submit every item below for admin review and a verified badge when your subscription is active.',
                    ),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      'After you tap Submit, each completed upload is saved privately. If interrupted, retry the submission; completed files will remain saved.',
                    ),
                  ),
                  if (status == 'rejected' &&
                      state.businessVerificationReviewNote != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          t(
                            'Please correct and resubmit: {note}',
                            params: {
                              'note': state.businessVerificationReviewNote!,
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (state.userRole == 'Technician' && docs.isEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      t(
                        'No registered services were found. Please sign out and contact support before submitting documents.',
                      ),
                    ),
                  ],
                  if (isSupplier) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: taxIdentificationController,
                      decoration: InputDecoration(
                        labelText: t('Company tax identification number'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  for (final document in docs)
                    _documentTile(state, document, canUpload: canUpload),
                  const SizedBox(height: 12),
                  if (canUpload)
                    FilledButton.icon(
                      onPressed: submitting ? null : () => submit(state),
                      icon: submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_outline),
                      label: Text(
                        submitting
                            ? t('Uploading securely…')
                            : t('Submit for review'),
                      ),
                    ),
                  if (widget.allowSkip) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: submitting
                          ? null
                          : () => Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const MainNavigation(),
                              ),
                            ),
                      child: Text(t('Skip for now')),
                    ),
                  ],
                  if (state.businessVerificationHistory.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _verificationHistory(state),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _documentTile(
    AppState state,
    _DocumentRequirement document, {
    required bool canUpload,
  }) {
    final selected = selectedFiles[document.key];
    final uploadState = uploadStates[document.key];
    final exists = state.businessVerificationDocuments.containsKey(
      document.key,
    );
    final t = state.tr;
    final label = switch (uploadState) {
      VerificationUploadState.uploading => t('Uploading securely…'),
      VerificationUploadState.failed => t(
        'Upload failed. Tap Submit to retry.',
      ),
      VerificationUploadState.uploaded => t('Saved privately'),
      null =>
        selected?.fileName ?? (exists ? t('Saved privately') : t('Required')),
    };
    return Card(
      child: ListTile(
        leading: Icon(
          uploadState == VerificationUploadState.uploading
              ? Icons.cloud_upload_outlined
              : uploadState == VerificationUploadState.failed
              ? Icons.error_outline
              : selected != null || exists
              ? Icons.check_circle
              : Icons.upload_file_outlined,
          color: uploadState == VerificationUploadState.failed
              ? Theme.of(context).colorScheme.error
              : selected != null || exists
              ? Colors.green
              : Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          t(
            document.serviceName == null
                ? document.title
                : 'Certificate or license: {service}',
            params: document.serviceName == null
                ? null
                : {'service': document.serviceName!},
          ),
        ),
        subtitle: uploadState == VerificationUploadState.uploading
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label),
                  const SizedBox(height: 6),
                  const LinearProgressIndicator(),
                ],
              )
            : Text(label),
        trailing: canUpload
            ? Wrap(
                spacing: 0,
                children: [
                  if (selected != null)
                    IconButton(
                      tooltip: t('Remove selected file'),
                      onPressed: submitting
                          ? null
                          : () => setState(() {
                              selectedFiles.remove(document.key);
                              uploadStates.remove(document.key);
                            }),
                      icon: const Icon(Icons.close),
                    ),
                  IconButton(
                    tooltip: selected == null
                        ? t('Choose document')
                        : t('Replace selected document'),
                    onPressed: submitting ? null : () => chooseFile(document),
                    icon: const Icon(Icons.attach_file),
                  ),
                ],
              )
            : null,
      ),
    );
  }

  Widget _verificationHistory(AppState state) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            state.tr('Verification history'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final entry in state.businessVerificationHistory)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(switch (entry.eventType) {
                'approved' => Icons.check_circle_outline,
                'rejected' => Icons.error_outline,
                _ => Icons.upload_file_outlined,
              }),
              title: Text(switch (entry.eventType) {
                'approved' => state.tr('Documents approved'),
                'rejected' => state.tr('Changes requested'),
                _ => state.tr('Documents submitted'),
              }),
              subtitle: Text(
                [
                  entry.createdAt.toString().split('.').first,
                  if (entry.note != null && entry.note!.isNotEmpty) entry.note!,
                ].join('\n'),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _statusPanel({
    required IconData icon,
    required String title,
    required String message,
    Widget? action,
  }) {
    final t = context.watch<AppState>().tr;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              t(title),
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(t(message), textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 20), action],
            if (context
                .watch<AppState>()
                .businessVerificationHistory
                .isNotEmpty) ...[
              const SizedBox(height: 20),
              _verificationHistory(context.watch<AppState>()),
            ],
          ],
        ),
      ),
    );
  }
}

class _DocumentRequirement {
  final String key;
  final String type;
  final String title;
  final String? serviceName;

  const _DocumentRequirement({
    required this.key,
    required this.type,
    required this.title,
    this.serviceName,
  });
}
