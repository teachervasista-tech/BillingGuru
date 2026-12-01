import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings/app_settings_provider.dart';
import '../features/auth/presentation/auth_providers.dart';
import '../features/auth/presentation/screens/login_screen.dart';
import '../features/auth/presentation/screens/registration_screen.dart';
import '../licensing/license_gate.dart';
import '../licensing/license_guard.dart';
import 'router/app_router.dart';
import 'theme.dart';

final _loginNavigatorKey = GlobalKey<NavigatorState>();

class BillingGuru extends ConsumerWidget {
  const BillingGuru({super.key});

  /// Wraps the app in the license gate (license screen / renewal banner).
  /// Without a license service (web, tests) the app is shown as-is.
  static Widget _gate(GlobalKey<NavigatorState> navigatorKey, Widget? child) {
    final service = LicenseGuard.service;
    if (service == null || child == null) {
      return child ?? const SizedBox.shrink();
    }
    return LicenseGate(
      service: service,
      navigatorKey: navigatorKey,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeId = ref.watch(
      appSettingsProvider.select((settings) => settings.colorThemeId),
    );
    final theme = buildAppTheme(AppColorTheme.byId(themeId));
    final user = ref.watch(currentUserProvider);

    if (user != null && !user.mustChangePassword) {
      final router = ref.watch(appRouterProvider);
      return MaterialApp.router(
        title: 'Katha Pustakam',
        theme: theme,
        routerConfig: router,
        builder: (context, child) =>
            _gate(router.routerDelegate.navigatorKey, child),
      );
    }

    return MaterialApp(
      title: 'Katha Pustakam',
      theme: theme,
      navigatorKey: _loginNavigatorKey,
      builder: (context, child) => _gate(_loginNavigatorKey, child),
      home: user != null
          ? const RequiredPasswordChangeScreen()
          : switch (ref.watch(needsRegistrationProvider)) {
              // Android first run: register the shop's admin first.
              AsyncData(value: true) => const RegistrationScreen(),
              AsyncLoading(hasValue: false) => const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
              _ => const LoginScreen(),
            },
    );
  }
}
