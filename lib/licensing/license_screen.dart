import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'keygen_client.dart';
import 'license_config.dart';
import 'license_service.dart';
import 'license_state.dart';
import 'machine_file.dart';
import 'machine_fingerprint.dart';

/// Shows license status and the Machine ID, activates online with a Keygen
/// license key, imports machine files for offline activation, and checks
/// Keygen for renewals.
class LicenseScreen extends StatefulWidget {
  const LicenseScreen({super.key, required this.service});

  final LicenseService service;

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  final _keyCtrl = TextEditingController();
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
    _svc.storedLicenseKey().then((k) {
      if (mounted && k != null && _keyCtrl.text.isEmpty) _keyCtrl.text = k;
    });
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  void _say(String msg, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _note = msg;
      _noteIsError = error;
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await job();
    } on MachineFileException catch (e) {
      _say(e.message, error: true);
    } on KeygenApiException catch (e) {
      _say(e.message, error: true);
    } on KeygenOfflineException catch (e) {
      _say('$e', error: true);
    } catch (e) {
      _say('Something went wrong: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _report(LicenseState s, String ok) =>
      _say(s.fullAccess ? '$ok ${s.message}' : s.message, error: !s.fullAccess);

  Future<void> _activate() => _run(() async {
    final s = await _svc.activateOnline(_keyCtrl.text);
    _report(s, 'Activated.');
  });

  Future<void> _sync() => _run(() async {
    final s = await _svc.syncOnline(interactive: true);
    if (s != null) _report(s, 'License refreshed.');
  });

  Future<void> _import() => _run(() async {
    final picked = await openFile(
      confirmButtonText: 'Import',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Machine file', extensions: ['lic', 'txt']),
      ],
    );
    final path = picked?.path;
    if (path == null) return;

    final typed = _keyCtrl.text.trim();
    try {
      final s = await _svc.importMachineFile(
        path,
        licenseKey: typed.isEmpty ? null : typed,
      );
      _report(s, 'Machine file imported.');
    } on MachineFileException catch (e) {
      if (e.code != 'LICENSE_KEY_REQUIRED') rethrow;
      final key = await _askForKey();
      if (key == null || key.isEmpty) return;
      _keyCtrl.text = key;
      final s = await _svc.importMachineFile(path, licenseKey: key);
      _report(s, 'Machine file imported.');
    }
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
          decoration: const InputDecoration(
            hintText: 'The license key from Keygen',
          ),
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
    final text = Theme.of(context).textTheme;
    final online = _svc.canActivateOnline;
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
                  Text('Machine ID', style: text.titleMedium),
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
                          child: SelectableText(
                            displayFingerprint(_fingerprint!),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 14,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: _fingerprint!),
                            );
                            _say('Machine ID copied.');
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('Copy'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 24),
                  Text('License key', style: text.titleMedium),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _keyCtrl,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'The license key from Keygen',
                    ),
                    onSubmitted: online && !_busy ? (_) => _activate() : null,
                  ),
                  const SizedBox(height: 12),
                  if (online) ...[
                    FilledButton.icon(
                      onPressed: _busy || _fingerprint == null
                          ? null
                          : _activate,
                      icon: const Icon(Icons.cloud_done),
                      label: const Text('Activate online'),
                    ),
                    const SizedBox(height: 12),
                    if (state?.hasStoredKey ?? false) ...[
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _sync,
                        icon: const Icon(Icons.sync),
                        label: const Text('Check for renewal now'),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _import,
                    icon: const Icon(Icons.file_open),
                    label: const Text('Import machine file (offline)'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'No internet? Send the Machine ID to support. You will '
                    'get a machine file (.lic) made for this computer only.',
                    style: text.bodySmall,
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
                    style: text.bodySmall,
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
                  if (state.licenseName != null) ...[
                    const SizedBox(height: 8),
                    Text('Licensed to: ${state.licenseName}'),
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
