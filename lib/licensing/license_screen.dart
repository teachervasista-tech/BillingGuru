import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:license_core/license_core.dart';

import 'license_config.dart';

/// Shows license status and the Machine ID, saves the activation request to
/// a pen drive, and imports `.license` files.
class LicenseScreen extends StatefulWidget {
  const LicenseScreen({super.key, required this.service});

  final LicenseService service;

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  String? _fingerprint;
  String? _fingerprintError;
  String? _note;
  bool _noteIsError = false;
  bool _busy = false;

  LicenseService get _svc => widget.service;

  @override
  void initState() {
    super.initState();
    _svc.fingerprint().then(
      (fp) {
        if (mounted) setState(() => _fingerprint = fp);
      },
      onError: (Object e) {
        if (mounted) setState(() => _fingerprintError = '$e');
      },
    );
  }

  void _say(String msg, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _note = msg;
      _noteIsError = error;
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } on LicenseFileException catch (e) {
      _say(e.message, error: true);
    } catch (e) {
      _say('Something went wrong: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveRequest() => _run(() async {
    final dir = await getDirectoryPath(
      confirmButtonText: 'Save activation request here',
    );
    if (dir == null) return;
    final f = await _svc.saveActivationRequest(dir);
    _say('Saved: ${f.path}\nTake this file to the licensing laptop.');
  });

  Future<void> _import() => _run(() async {
    final picked = await openFile(
      confirmButtonText: 'Import',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'License file', extensions: ['license', 'lic']),
      ],
    );
    final path = picked?.path;
    if (path == null) return;

    String? key;
    if (path.toLowerCase().endsWith('.lic')) {
      key = await _askForKey();
      if (key == null) return;
    }
    final s = await _svc.importFromPath(path, licenseKey: key);
    _say(
      s.fullAccess ? 'License imported. ${s.message}' : s.message,
      error: !s.fullAccess,
    );
  });

  Future<String?> _askForKey() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('License key'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'XXXXXX-XXXXXX-...'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LicenseState>(
      stream: _svc.changes,
      initialData: _svc.state,
      builder: (context, snap) {
        final state = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: const Text('License'),
            automaticallyImplyLeading: Navigator.of(context).canPop(),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  if (state != null) _StatusCard(state: state),
                  const SizedBox(height: 24),
                  Text(
                    'Machine ID',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_fingerprintError != null)
                    Text(
                      _fingerprintError!,
                      style: const TextStyle(color: Colors.red),
                    )
                  else if (_fingerprint == null)
                    const LinearProgressIndicator()
                  else
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            HardwareId.display(_fingerprint!),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 16,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: _fingerprint!),
                            );
                            _say('Full Machine ID copied.');
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('Copy'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy || _fingerprint == null
                        ? null
                        : _saveRequest,
                    icon: const Icon(Icons.usb),
                    label: const Text('Save activation request (to pen drive)'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _import,
                    icon: const Icon(Icons.file_open),
                    label: const Text('Import license file'),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                  ],
                  if (_note != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _note!,
                      style: TextStyle(
                        color: _noteIsError
                            ? Colors.red.shade700
                            : Colors.green.shade800,
                      ),
                    ),
                  ],
                  const SizedBox(height: 32),
                  Text(
                    'To renew or for help: $kSupportContact',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.state});

  final LicenseState state;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, String title) = switch (state.status) {
      LicenseStatus.active => (Icons.verified, Colors.green, 'Licensed'),
      LicenseStatus.expiringSoon => (
        Icons.schedule,
        Colors.orange,
        'Renewal due soon',
      ),
      LicenseStatus.grace => (
        Icons.warning_amber,
        Colors.deepOrange,
        'License ended – grace period',
      ),
      LicenseStatus.expired => (
        Icons.lock_clock,
        Colors.red,
        'License ended – read-only',
      ),
      LicenseStatus.notActivated => (
        Icons.key_off,
        Colors.blueGrey,
        'Not activated',
      ),
      LicenseStatus.invalid => (Icons.gpp_bad, Colors.red, 'License problem'),
      LicenseStatus.clockTampered => (
        Icons.history_toggle_off,
        Colors.red,
        'Date and time problem',
      ),
    };
    final f = state.file;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 36),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(state.message),
                  if (f?.licenseName != null) ...[
                    const SizedBox(height: 8),
                    Text('Licensed to: ${f!.licenseName}'),
                  ],
                  if (state.errorCode != null)
                    Text(
                      'Code: ${state.errorCode}',
                      style: Theme.of(context).textTheme.bodySmall,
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
