import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/navigation/app_navigation_shell.dart';
import '../../../core/settings/app_settings_provider.dart';
import '../../../core/sync/sync_outbox.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../channels/presentation/payouts_tab.dart';
import 'day_close_tab.dart';
import 'reconciliation_tab.dart';

/// Payments: close the till at the end of the day, and check UPI / card
/// payments against bank and provider statements.
class PaymentsScreen extends ConsumerWidget {
  const PaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canReconcile = ref.watch(canProvider(Permission.viewReports));
    final tabs = [
      (
        label: 'Day close',
        icon: Icons.point_of_sale,
        child: const DayCloseTab(),
      ),
      if (canReconcile)
        (
          label: 'Reconciliation',
          icon: Icons.fact_check_outlined,
          child: const ReconciliationTab(),
        ),
      // Zomato / Swiggy payouts, on the PC (the payout files are there).
      if (canReconcile &&
          ref.watch(appFeaturesProvider).ordersEnabled &&
          !SyncOutbox.enabled)
        (
          label: 'Online payouts',
          icon: Icons.delivery_dining,
          child: const PayoutsTab(),
        ),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          leading: ShellMenuButton.maybe(context),
          title: const Text('Payments'),
          bottom: tabs.length > 1
              ? TabBar(
                  tabs: [
                    for (final tab in tabs)
                      Tab(icon: Icon(tab.icon), text: tab.label),
                  ],
                )
              : null,
        ),
        body: TabBarView(children: [for (final tab in tabs) tab.child]),
      ),
    );
  }
}
