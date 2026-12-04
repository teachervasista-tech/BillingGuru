import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../../core/sync/sync_outbox.dart';
import '../../checkout/domain/payment.dart';

/// Money taken and refunded with one payment method during a till session.
class MethodTotals {
  const MethodTotals({
    this.bills = 0,
    this.receivedCents = 0,
    this.refundedCents = 0,
  });

  final int bills;
  final int receivedCents;
  final int refundedCents;

  int get netCents => receivedCents - refundedCents;

  Map<String, Object?> toJson() => {
    'bills': bills,
    'received': receivedCents,
    'refunded': refundedCents,
  };

  factory MethodTotals.fromJson(Map<String, Object?> json) => MethodTotals(
    bills: json['bills'] as int? ?? 0,
    receivedCents: json['received'] as int? ?? 0,
    refundedCents: json['refunded'] as int? ?? 0,
  );
}

/// What the till took since it was last closed.
class DayCloseSummary {
  const DayCloseSummary({
    required this.from,
    required this.to,
    required this.byMethod,
    required this.bills,
    required this.voided,
  });

  final DateTime from;
  final DateTime to;

  /// Keyed by [PaymentMethod.name]; always has every method.
  final Map<String, MethodTotals> byMethod;
  final int bills;
  final int voided;

  MethodTotals get cash => byMethod[PaymentMethod.cash.name]!;

  int get netCents => byMethod.values.fold(0, (s, m) => s + m.netCents);

  /// Opening float plus cash taken, less cash refunded.
  int expectedCash(int openingCents) => openingCents + cash.netCents;
}

/// A closed till session (Z report).
class ShiftRecord {
  const ShiftRecord({
    required this.id,
    required this.openedAt,
    required this.closedAt,
    required this.openingCashCents,
    required this.countedCashCents,
    required this.expectedCashCents,
    required this.byMethod,
    this.deviceId,
    this.userName,
    this.notes,
  });

  final String id;
  final String? deviceId;
  final String? userName;
  final DateTime openedAt;
  final DateTime closedAt;
  final int openingCashCents;
  final int countedCashCents;
  final int expectedCashCents;
  final Map<String, MethodTotals> byMethod;
  final String? notes;

  int get varianceCents => countedCashCents - expectedCashCents;
}

class DayCloseService {
  DayCloseService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  /// Sales of this till: on every device its own sales have no device id
  /// (the PC stamps phone sales with the phone's id).
  static const _thisTill = 's.device_id IS NULL';

  /// When the current session started: the last close of this till, or the
  /// start of today.
  Future<DateTime> sessionStart({DateTime? now}) async {
    final db = await database.database;
    final rows = await db.rawQuery(
      'SELECT MAX(closed_at) AS last FROM shifts WHERE device_id IS NULL',
    );
    final last = rows.first['last'] as String?;
    if (last != null) return DateTime.parse(last);
    final today = now ?? DateTime.now();
    return DateTime(today.year, today.month, today.day);
  }

  Future<DayCloseSummary> summary({
    DateTime? from,
    DateTime? to,
    bool allDevices = false,
  }) async {
    final db = await database.database;
    final start = from ?? await sessionStart();
    final end = to ?? DateTime.now();
    final args = [start.toIso8601String(), end.toIso8601String()];
    final scope = allDevices ? '1 = 1' : _thisTill;

    final received = await db.rawQuery('''
      SELECT s.method, COUNT(DISTINCT s.sale_id) AS bills,
             SUM(s.amount_cents) AS amount
      FROM payment_lines s
      WHERE $scope AND s.created_at >= ? AND s.created_at < ?
      GROUP BY s.method
    ''', args);
    final refunded = await db.rawQuery('''
      SELECT CASE
               WHEN COALESCE(r.refund_method, s.payment_method) = 'split'
               THEN 'cash'
               ELSE COALESCE(r.refund_method, s.payment_method)
             END AS method,
             SUM(r.refund_cents) AS amount
      FROM sale_returns r
      INNER JOIN sales s ON s.id = r.sale_id
      WHERE $scope AND r.created_at >= ? AND r.created_at < ?
      GROUP BY 1
    ''', args);
    final counts = await db.rawQuery('''
      SELECT COUNT(*) AS bills,
             SUM(CASE WHEN status = 'voided' THEN 1 ELSE 0 END) AS voided
      FROM sales s
      WHERE $scope AND s.created_at >= ? AND s.created_at < ?
    ''', args);

    final byMethod = <String, MethodTotals>{
      for (final method in PaymentMethod.values)
        method.name: const MethodTotals(),
    };
    for (final row in received) {
      final key = row.stringOf('method');
      final current = byMethod[key] ?? const MethodTotals();
      byMethod[key] = MethodTotals(
        bills: row.intOf('bills'),
        receivedCents: row.intOf('amount'),
        refundedCents: current.refundedCents,
      );
    }
    for (final row in refunded) {
      final key = row.stringOf('method');
      final current = byMethod[key] ?? const MethodTotals();
      byMethod[key] = MethodTotals(
        bills: current.bills,
        receivedCents: current.receivedCents,
        refundedCents: row.intOf('amount'),
      );
    }
    return DayCloseSummary(
      from: start,
      to: end,
      byMethod: byMethod,
      bills: counts.first.intOf('bills'),
      voided: counts.first.intOf('voided'),
    );
  }

  /// Closes this till's session: saves the count and starts a new session.
  Future<ShiftRecord> close({
    required DayCloseSummary summary,
    required int openingCashCents,
    required int countedCashCents,
    String? userId,
    String? notes,
  }) async {
    final db = await database.database;
    final record = ShiftRecord(
      id: _uuid.v4(),
      openedAt: summary.from,
      closedAt: summary.to,
      openingCashCents: openingCashCents,
      countedCashCents: countedCashCents,
      expectedCashCents: summary.expectedCash(openingCashCents),
      byMethod: summary.byMethod,
      notes: (notes?.trim().isEmpty ?? true) ? null : notes!.trim(),
    );
    await db.transaction((txn) async {
      await txn.insert('shifts', {
        'id': record.id,
        'user_id': userId,
        'opened_at': record.openedAt.toIso8601String(),
        'closed_at': record.closedAt.toIso8601String(),
        'opening_cash_cents': record.openingCashCents,
        'counted_cash_cents': record.countedCashCents,
        'expected_cash_cents': record.expectedCashCents,
        'variance_cents': record.varianceCents,
        'totals_json': jsonEncode({
          for (final e in record.byMethod.entries) e.key: e.value.toJson(),
        }),
        'notes': record.notes,
      });
      if (SyncOutbox.enabled) await _recordShift(txn, record.id);
    });
    return record;
  }

  Future<void> _recordShift(Transaction txn, String id) async {
    await SyncOutbox.record(
      txn,
      kind: 'shift',
      rows: [await SyncOutbox.rowOf(txn, 'shifts', id)],
    );
  }

  /// Closed sessions, newest first. On the PC this includes phones' closes.
  Future<List<ShiftRecord>> history({int limit = 60}) async {
    final db = await database.database;
    final rows = await db.rawQuery(
      '''
      SELECT sh.*, u.display_name AS user_name, d.name AS device_name
      FROM shifts sh
      LEFT JOIN users u ON u.id = sh.user_id
      LEFT JOIN paired_devices d ON d.id = sh.device_id
      ORDER BY sh.closed_at DESC
      LIMIT ?
    ''',
      [limit],
    );
    return [
      for (final row in rows)
        ShiftRecord(
          id: row.stringOf('id'),
          deviceId:
              row.stringOrNull('device_name') ?? row.stringOrNull('device_id'),
          userName: row.stringOrNull('user_name'),
          openedAt: row.dateOf('opened_at'),
          closedAt: row.dateOf('closed_at'),
          openingCashCents: row.intOf('opening_cash_cents'),
          countedCashCents: row.intOf('counted_cash_cents'),
          expectedCashCents: row.intOf('expected_cash_cents'),
          byMethod: {
            for (final e in (jsonDecode(
              row.stringOf('totals_json', '{}'),
            ) as Map).entries)
              e.key as String: MethodTotals.fromJson(
                Map<String, Object?>.from(e.value as Map),
              ),
          },
          notes: row.stringOrNull('notes'),
        ),
    ];
  }
}

/// Plain-text Z report for the receipt printer.
String formatZReport(
  ShiftRecord shift, {
  required String businessName,
  required String Function(int cents) amount,
  int width = 42,
}) {
  String row(String left, String right) {
    final gap = width - left.length - right.length;
    return gap > 0
        ? '$left${' ' * gap}$right'
        : '$left\n${right.padLeft(width)}';
  }

  String center(String text) => text.length >= width
      ? text
      : '${' ' * ((width - text.length) ~/ 2)}$text';
  final rule = '-' * width;
  final time = DateFormat('dd/MM/yyyy HH:mm');
  final out = StringBuffer()
    ..writeln(center(businessName))
    ..writeln(center('DAY CLOSE (Z REPORT)'))
    ..writeln()
    ..writeln(row('From', time.format(shift.openedAt)))
    ..writeln(row('To', time.format(shift.closedAt)));
  if (shift.userName != null) out.writeln(row('Closed by', shift.userName!));
  if (shift.deviceId != null) out.writeln(row('Till', shift.deviceId!));
  out
    ..writeln(rule)
    ..writeln(row('Method', 'Net'));
  var total = 0;
  for (final method in PaymentMethod.values) {
    final totals = shift.byMethod[method.name];
    if (totals == null ||
        (totals.receivedCents == 0 && totals.refundedCents == 0)) {
      continue;
    }
    total += totals.netCents;
    out.writeln(
      row('${method.label} (${totals.bills})', amount(totals.netCents)),
    );
    if (totals.refundedCents != 0) {
      out.writeln(row('  incl. refunds', '-${amount(totals.refundedCents)}'));
    }
  }
  out
    ..writeln(rule)
    ..writeln(row('TOTAL', amount(total)))
    ..writeln(rule)
    ..writeln(row('Opening cash', amount(shift.openingCashCents)))
    ..writeln(row('Expected cash', amount(shift.expectedCashCents)))
    ..writeln(row('Counted cash', amount(shift.countedCashCents)))
    ..writeln(
      row(
        shift.varianceCents >= 0 ? 'Over' : 'Short',
        amount(shift.varianceCents.abs()),
      ),
    );
  if (shift.notes != null) {
    out
      ..writeln()
      ..writeln(shift.notes);
  }
  return out.toString();
}
