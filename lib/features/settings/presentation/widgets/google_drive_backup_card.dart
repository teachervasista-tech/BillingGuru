import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/widgets/section_card.dart';
import '../../../../core/backup/backup_providers.dart';
import '../../../../core/backup/drive_backup_service.dart';
import 'restore_backup.dart';

/// Settings → Data (Android): copy the automatic backup to Google Drive.
class GoogleDriveBackupCard extends ConsumerStatefulWidget {
  const GoogleDriveBackupCard({super.key, required this.canConfigure});

  /// Connect, disconnect and restore are for users who may configure the
  /// system; everyone can see the status and back up.
  final bool canConfigure;

  @override
  ConsumerState<GoogleDriveBackupCard> createState() =>
      _GoogleDriveBackupCardState();
}

class _GoogleDriveBackupCardState extends ConsumerState<GoogleDriveBackupCard> {
  bool _busy = false;

  DriveBackupService get _service => ref.read(driveBackupServiceProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _message('$error');
    } finally {
      ref.invalidate(driveBackupStatusProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _connect() => _run(() async {
    // Make sure there is a backup to send right away.
    await ref.read(autoBackupServiceProvider).runIfDue();
    ref.invalidate(autoBackupStatusProvider);
    final status = await _service.connect();
    _message(
      status.lastError ??
          'Connected to ${status.account}. Backups now go to Google Drive.',
    );
  });

  Future<void> _backupNow() => _run(() async {
    await ref.read(autoBackupServiceProvider).run();
    ref.invalidate(autoBackupStatusProvider);
    final status = await _service.uploadIfDue();
    _message(status.lastError ?? 'Backup copied to Google Drive.');
  });

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop Google Drive backup?'),
        content: const Text(
          'New backups will stay on this phone only. Backups already in '
          'Google Drive are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _run(_service.disconnect);
  }

  Future<void> _restore() => _run(() async {
    final backups = await _service.backups();
    if (!mounted) return;
    if (backups.isEmpty) {
      _message('There are no backups in Google Drive yet.');
      return;
    }
    final chosen = await showDialog<DriveBackup>(
      context: context,
      builder: (context) => _ChooseDriveBackupDialog(backups: backups),
    );
    if (chosen == null) return;
    final bytes = await _service.download(chosen);
    if (!mounted) return;
    if (await confirmAndRestoreBackup(context, ref, bytes)) {
      _message('Backup restored.');
    }
  });

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(driveBackupStatusProvider).value;
    if (status == null || !status.available) return const SizedBox.shrink();
    final textTheme = Theme.of(context).textTheme;
    final errorColor = Theme.of(context).colorScheme.error;

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SectionCard(
        key: const Key('googleDriveBackupCard'),
        title: 'Google Drive backup',
        description: status.connected
            ? 'Each automatic backup is also copied to the '
                  '"${DriveBackupService.folderName}" folder in your Google '
                  'Drive, so your data is safe even if this phone is lost. '
                  'The last 30 days are kept.'
            : 'Keep your backups safe if this phone is lost or broken: '
                  'connect your Google account and each automatic backup is '
                  'copied to your own Google Drive. Nothing is sent anywhere '
                  'else, and the app can only see the files it creates.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (status.connected) ...[
              Text('Google account', style: textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(status.account!, key: const Key('driveAccount')),
              const SizedBox(height: 12),
              Text('Last copied to Drive', style: textTheme.labelLarge),
              const SizedBox(height: 4),
              Text(
                status.lastUploadAt == null
                    ? 'Not yet'
                    : DateFormat.yMMMd().add_Hm().format(status.lastUploadAt!),
                key: const Key('driveLastUpload'),
              ),
              if (status.lastUploadName case final String name)
                Text(name, style: textTheme.bodySmall),
            ],
            if (status.lastError case final String error) ...[
              const SizedBox(height: 8),
              Text(
                error,
                key: const Key('driveError'),
                style: textTheme.bodyMedium?.copyWith(color: errorColor),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                if (!status.connected && widget.canConfigure)
                  FilledButton.icon(
                    key: const Key('driveConnect'),
                    onPressed: _busy ? null : _connect,
                    icon: const Icon(Icons.add_to_drive),
                    label: const Text('Connect Google Drive'),
                  ),
                if (!status.connected && !widget.canConfigure)
                  Text(
                    'Ask an administrator to connect Google Drive.',
                    style: textTheme.bodySmall,
                  ),
                if (status.connected) ...[
                  FilledButton.icon(
                    key: const Key('driveBackupNow'),
                    onPressed: _busy ? null : _backupNow,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Back up to Drive now'),
                  ),
                  if (widget.canConfigure) ...[
                    OutlinedButton.icon(
                      key: const Key('driveRestore'),
                      onPressed: _busy ? null : _restore,
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: const Text('Restore from Drive'),
                    ),
                    TextButton(
                      key: const Key('driveDisconnect'),
                      onPressed: _busy ? null : _disconnect,
                      child: const Text('Disconnect'),
                    ),
                  ],
                ],
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChooseDriveBackupDialog extends StatelessWidget {
  const _ChooseDriveBackupDialog({required this.backups});

  final List<DriveBackup> backups;

  static String _size(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Restore from Google Drive'),
      content: SizedBox(
        width: 420,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: backups.length,
          itemBuilder: (context, index) {
            final backup = backups[index];
            final when = backup.modifiedTime == null
                ? backup.name
                : DateFormat.yMMMd().add_Hm().format(
                    backup.modifiedTime!.toLocal(),
                  );
            return ListTile(
              leading: Icon(
                backup.fromThisDevice
                    ? Icons.phone_android
                    : Icons.devices_other,
              ),
              title: Text(when),
              subtitle: Text(
                [
                  backup.fromThisDevice ? 'This phone' : 'Another device',
                  _size(backup.size),
                ].where((s) => s.isNotEmpty).join(' · '),
              ),
              onTap: () => Navigator.pop(context, backup),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
