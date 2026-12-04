import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:play_install_referrer/play_install_referrer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_platform.dart';
import '../core/settings/app_settings_provider.dart';
import '../core/sync/sync_pairing.dart';
import '../core/sync/sync_providers.dart';
import 'data_refresh.dart';

/// Runs phone ↔ PC sync for the whole app:
///
/// * PC: serves the sync API to paired phones.
/// * Phone: sends changes to the PC and receives users and products, while
///   the app is in front.
///
/// Either way, screens reload when data arrives from the other side.
class SyncHost extends ConsumerStatefulWidget {
  const SyncHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SyncHost> createState() => _SyncHostState();
}

class _SyncHostState extends ConsumerState<SyncHost>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _changes;
  StreamSubscription<void>? _settings;
  Timer? _debounce;

  static const _referrerCheckedKey = 'sync_install_referrer_checked';

  @override
  void initState() {
    super.initState();
    if (AppPlatform.isDesktop) {
      final server = ref.read(syncServerProvider);
      unawaited(server.start());
      _changes = server.changes.listen((_) => _reloadSoon());
    } else {
      final client = ref.read(syncClientProvider);
      _changes = client.pulled.listen((_) => _reloadSoon());
      _settings = client.settingsChanged.listen(
        (_) => unawaited(ref.read(appSettingsProvider.notifier).load()),
      );
      WidgetsBinding.instance.addObserver(this);
      unawaited(_startPhone());
    }
  }

  Future<void> _startPhone() async {
    final client = ref.read(syncClientProvider);
    await client.init();
    if (client.status.value.isPaired) {
      client.start();
    } else {
      await _pairFromInstallReferrer();
    }
  }

  /// Installed from the PC's QR: the Play Store passes the pairing details
  /// on, so the phone pairs without a second scan. Tried once only.
  Future<void> _pairFromInstallReferrer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_referrerCheckedKey) ?? false) return;
      await prefs.setBool(_referrerCheckedKey, true);
      final details = await PlayInstallReferrer.installReferrer;
      final qr = PairingQr.parse(details.installReferrer ?? '');
      if (qr == null) return;
      await ref.read(syncClientProvider).pair(qr, deviceName: 'Phone');
      if (mounted) refreshDataProviders(ref);
    } catch (_) {
      // Not from Play, expired code, PC not reachable: pair by scanning.
    }
  }

  void _reloadSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) refreshDataProviders(ref);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final client = ref.read(syncClientProvider);
    switch (state) {
      case AppLifecycleState.resumed:
        client.start();
      case AppLifecycleState.paused:
        // Send what is waiting, then rest until the app is back in front.
        unawaited(client.syncNow());
        client.stop();
      default:
        break;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _changes?.cancel();
    _settings?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
