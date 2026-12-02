import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/backup/backup_providers.dart';
import '../core/config/app_platform.dart';

/// Makes a backup when the app window is closed, so the day's last sales are
/// in the backup folder even if this computer does not start again.
///
/// The Windows runner (windows/runner/flutter_window.cpp) holds the window
/// open and calls `beforeClose` on [channel]; the window closes when this
/// call returns.
class AutoBackupOnExit extends ConsumerStatefulWidget {
  const AutoBackupOnExit({super.key, required this.child});

  final Widget child;

  static const channel = MethodChannel('billing_guru/lifecycle');

  /// Closing is never blocked longer than this (e.g. a slow network drive).
  static const timeout = Duration(seconds: 60);

  @override
  ConsumerState<AutoBackupOnExit> createState() => _AutoBackupOnExitState();
}

class _AutoBackupOnExitState extends ConsumerState<AutoBackupOnExit>
    with WidgetsBindingObserver {
  bool _saving = false;
  bool _backgroundRunning = false;

  /// On mobile a backup is made when the app goes to the background, at most
  /// this often (Android/iOS never "close" an app the way a window closes).
  static const _mobileMinInterval = Duration(minutes: 30);

  @override
  void initState() {
    super.initState();
    AutoBackupOnExit.channel.setMethodCallHandler(_handle);
    if (AppPlatform.isMobile) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_backupInBackground());
  }

  Future<void> _backupInBackground() async {
    if (_backgroundRunning) return;
    _backgroundRunning = true;
    try {
      final service = ref.read(autoBackupServiceProvider);
      final last = (await service.status()).lastAt;
      if (last == null ||
          DateTime.now().difference(last) >= _mobileMinInterval) {
        await service.run().timeout(AutoBackupOnExit.timeout);
      }
      // Also retries an upload that failed earlier (e.g. no internet then).
      await ref
          .read(driveBackupServiceProvider)
          .uploadIfDue()
          .timeout(AutoBackupOnExit.timeout);
    } catch (_) {
      // A failed background backup is recorded by the service; ignore here.
    } finally {
      _backgroundRunning = false;
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    if (call.method != 'beforeClose') {
      throw MissingPluginException(call.method);
    }
    if (mounted) setState(() => _saving = true);
    try {
      await ref
          .read(autoBackupServiceProvider)
          .run()
          .timeout(AutoBackupOnExit.timeout);
    } catch (_) {
      // Never keep the user from closing the app.
    }
    return null;
  }

  @override
  void dispose() {
    AutoBackupOnExit.channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Always a Stack, so showing the overlay does not rebuild the app.
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        if (_saving)
          const Positioned.fill(
            child: ColoredBox(
              color: Color(0xCC000000),
              child: Center(
                child: Text(
                  'Saving backup before closing…',
                  textDirection: TextDirection.ltr,
                  style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 20),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
