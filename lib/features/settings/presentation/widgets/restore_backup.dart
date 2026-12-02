import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/data_refresh.dart';
import '../../../../core/backup/backup_providers.dart';

/// Shows what [bytes] contains, asks before replacing all data, then
/// restores. Returns true if the backup was restored. Throws
/// `BackupException` for a file that is not a valid backup.
Future<bool> confirmAndRestoreBackup(
  BuildContext context,
  WidgetRef ref,
  Uint8List bytes,
) async {
  final service = ref.read(backupServiceProvider);
  final manifest = service.inspect(bytes);
  if (!context.mounted) return false;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Restore backup?'),
      content: Text(
        'Backup from '
        '${DateFormat.yMMMd().add_Hm().format(manifest.createdAt)} '
        '(version ${manifest.appVersion}).\n\n'
        'All current products, sales, expenses, customers, settings and '
        'attachments will be replaced. Create a backup first if you may '
        'need the current data.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Replace my data'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;

  await service.restoreArchive(bytes);
  await refreshAllData(ref);
  return true;
}
