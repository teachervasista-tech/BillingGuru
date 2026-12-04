import 'package:flutter/material.dart';

import 'license_screen.dart';
import 'license_service.dart';
import 'license_state.dart';

/// Used from MaterialApp.builder (see `BillingGuru._gate`).
///
/// - Not activated / invalid / clock changed: shows only the license screen.
/// - Active: shows the app.
/// - Expiring soon / grace / expired: shows the app with a renewal banner.
///   When expired, `LicenseGuard` makes the data services read-only.
class LicenseGate extends StatelessWidget {
  const LicenseGate({
    super.key,
    required this.service,
    required this.navigatorKey,
    required this.child,
  });

  final LicenseService service;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LicenseState>(
      stream: service.changes,
      initialData: service.state,
      builder: (context, snap) {
        final state = snap.data;
        if (state == null) {
          return const ColoredBox(
            color: Colors.white,
            child: Center(child: CircularProgressIndicator()),
          );
        }

        if (!state.fullAccess && !state.readOnly) {
          // Own navigator so dialogs work on the license screen.
          return Navigator(
            onGenerateRoute: (_) => MaterialPageRoute(
              builder: (_) => LicenseScreen(service: service),
            ),
          );
        }

        return Column(
          children: [
            if (state.showRenewalBanner)
              _RenewalBanner(
                state: state,
                onOpen: () => navigatorKey.currentState?.push(
                  MaterialPageRoute(
                    builder: (_) => LicenseScreen(service: service),
                  ),
                ),
              ),
            Expanded(child: child),
          ],
        );
      },
    );
  }
}

class _RenewalBanner extends StatelessWidget {
  const _RenewalBanner({required this.state, required this.onOpen});

  final LicenseState state;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final urgent = state.status != LicenseStatus.expiringSoon;
    final bg = urgent ? const Color(0xFFB3261E) : const Color(0xFFF2B705);
    final fg = urgent ? Colors.white : Colors.black;
    return Material(
      color: bg,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(urgent ? Icons.lock_clock : Icons.schedule, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Text(state.message, style: TextStyle(color: fg)),
              ),
              TextButton(
                onPressed: onOpen,
                style: TextButton.styleFrom(foregroundColor: fg),
                child: const Text('RENEW / IMPORT'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
