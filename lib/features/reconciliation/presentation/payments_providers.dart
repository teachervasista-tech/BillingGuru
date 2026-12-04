import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/day_close_service.dart';
import '../data/reconciliation_service.dart';

final dayCloseServiceProvider = Provider<DayCloseService>(
  (ref) => DayCloseService(database: ref.watch(appDatabaseProvider)),
);

final reconciliationServiceProvider = Provider<ReconciliationService>(
  (ref) => ReconciliationService(database: ref.watch(appDatabaseProvider)),
);

/// Current till session; `true` includes paired phones (PC only).
final dayCloseSummaryProvider = FutureProvider.autoDispose
    .family<DayCloseSummary, bool>(
      (ref, allDevices) =>
          ref.watch(dayCloseServiceProvider).summary(allDevices: allDevices),
    );

final shiftHistoryProvider = FutureProvider.autoDispose<List<ShiftRecord>>(
  (ref) => ref.watch(dayCloseServiceProvider).history(),
);

class ReconciliationData {
  const ReconciliationData({
    required this.payments,
    required this.lines,
    required this.summary,
  });

  final List<AppPayment> payments;
  final List<SettlementLine> lines;
  final List<MethodReconciliation> summary;
}

/// Payments taken in [range] and statement lines up to 3 days later.
final reconciliationProvider = FutureProvider.autoDispose
    .family<ReconciliationData, ({DateTime from, DateTime to})>((
      ref,
      range,
    ) async {
      final service = ref.watch(reconciliationServiceProvider);
      return ReconciliationData(
        payments: await service.payments(from: range.from, to: range.to),
        lines: await service.lines(
          from: range.from,
          to: range.to.add(const Duration(days: 3)),
        ),
        summary: await service.summary(from: range.from, to: range.to),
      );
    });
