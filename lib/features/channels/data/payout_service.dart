import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../reconciliation/data/statement_parser.dart';
import '../domain/sales_channel.dart';

/// Which columns of a payout report hold what (-1 = not there).
class PayoutMapping {
  const PayoutMapping({
    required this.orderId,
    required this.net,
    this.date = -1,
    this.gross = -1,
    this.reference = -1,
    this.headerRow = 0,
  });

  final int orderId;

  /// What the app paid for the order.
  final int net;
  final int date;

  /// The order value the app shows (for information).
  final int gross;

  /// UTR of the bank transfer.
  final int reference;
  final int headerRow;

  bool get isComplete => orderId >= 0 && net >= 0;

  PayoutMapping copyWith({
    int? orderId,
    int? net,
    int? date,
    int? gross,
    int? reference,
  }) => PayoutMapping(
    orderId: orderId ?? this.orderId,
    net: net ?? this.net,
    date: date ?? this.date,
    gross: gross ?? this.gross,
    reference: reference ?? this.reference,
    headerRow: headerRow,
  );

  /// Finds the columns by their headings in the first rows.
  static PayoutMapping guess(List<List<String>> rows) {
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    int find(List<String> header, List<String> words, {int not = -1}) {
      for (final word in words) {
        for (var i = 0; i < header.length; i++) {
          if (i != not && header[i].contains(word)) return i;
        }
      }
      return -1;
    }

    for (var r = 0; r < rows.length && r < 10; r++) {
      final header = rows[r].map(norm).toList();
      final orderId = find(header, [
        'order id',
        'order no',
        'order number',
        'orderid',
        'order ref',
      ]);
      final net = find(header, [
        'net payout',
        'net payable',
        'payout amount',
        'settlement amount',
        'amount credited',
        'net amount',
        'final payout',
        'payout',
        'net',
      ], not: orderId);
      if (orderId < 0 || net < 0) continue;
      return PayoutMapping(
        orderId: orderId,
        net: net,
        date: find(header, ['payout date', 'settlement date', 'date']),
        gross: find(header, [
          'order value',
          'order total',
          'bill amount',
          'gross',
          'total',
        ], not: net),
        reference: find(header, ['utr', 'transaction id', 'reference']),
        headerRow: r,
      );
    }
    return const PayoutMapping(orderId: -1, net: -1);
  }
}

class ParsedPayout {
  const ParsedPayout({
    required this.orderId,
    required this.netCents,
    this.grossCents,
    this.paidOn,
    this.reference,
  });

  final String orderId;
  final int netCents;
  final int? grossCents;
  final DateTime? paidOn;
  final String? reference;
}

class PayoutImportResult {
  const PayoutImportResult({
    required this.added,
    required this.duplicates,
    required this.skipped,
  });

  final int added;
  final int duplicates;
  final int skipped;
}

enum PayoutStatus {
  /// Paid what the rates say (within a rupee).
  paid('Paid'),
  short('Paid less'),
  over('Paid more'),

  /// Not paid yet, and not expected yet.
  due('Not due yet'),
  overdue('Not paid');

  const PayoutStatus(this.label);

  final String label;
}

/// One online order and its money.
class PayoutRow {
  const PayoutRow({
    required this.saleId,
    required this.invoiceNumber,
    required this.channelId,
    required this.channelName,
    required this.externalOrderId,
    required this.orderedAt,
    required this.billedCents,
    required this.expected,
    required this.receivedCents,
    required this.paymentCount,
    required this.status,
  });

  final String saleId;
  final String invoiceNumber;
  final String channelId;
  final String channelName;
  final String externalOrderId;
  final DateTime orderedAt;

  /// Food value billed (before GST).
  final int billedCents;
  final PayoutEstimate expected;
  final int receivedCents;
  final int paymentCount;
  final PayoutStatus status;

  int get differenceCents => receivedCents - expected.netCents;
}

/// A payout line with no bill in the app.
class UnmatchedPayout {
  const UnmatchedPayout({
    required this.id,
    required this.channelName,
    required this.externalOrderId,
    required this.netCents,
    this.paidOn,
  });

  final String id;
  final String channelName;
  final String externalOrderId;
  final int netCents;
  final DateTime? paidOn;
}

class PayoutReport {
  const PayoutReport({required this.rows, required this.unmatched});

  final List<PayoutRow> rows;
  final List<UnmatchedPayout> unmatched;

  int get billedCents => rows.fold(0, (s, r) => s + r.billedCents);
  int get expectedCents => rows.fold(0, (s, r) => s + r.expected.netCents);
  int get receivedCents => rows.fold(0, (s, r) => s + r.receivedCents);
  int get deductionsCents =>
      rows.fold(0, (s, r) => s + r.expected.deductionsCents);

  /// Money still to come for orders that are past their payout day.
  int get overdueCents => rows
      .where((r) => r.status == PayoutStatus.overdue)
      .fold(0, (s, r) => s + r.expected.netCents);

  /// Short or over payments.
  int get varianceCents => rows
      .where(
        (r) => r.status == PayoutStatus.short || r.status == PayoutStatus.over,
      )
      .fold(0, (s, r) => s + r.differenceCents);
}

/// Imports the payout reports Zomato, Swiggy and others send, and checks
/// each online order was paid what its commission and fees say.
class PayoutService {
  PayoutService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  /// Differences up to this much count as paid (rounding of fees).
  static const toleranceCents = 100;

  static List<ParsedPayout> parse(
    List<List<String>> rows,
    PayoutMapping mapping,
  ) {
    String cell(List<String> row, int col) =>
        col >= 0 && col < row.length ? row[col].trim() : '';
    return [
      for (final row in rows.skip(mapping.headerRow + 1))
        if (cell(row, mapping.orderId).isNotEmpty &&
            StatementParser.parseAmount(cell(row, mapping.net)) != null)
          ParsedPayout(
            orderId: cell(row, mapping.orderId),
            netCents: StatementParser.parseAmount(cell(row, mapping.net))!,
            grossCents: StatementParser.parseAmount(cell(row, mapping.gross)),
            paidOn: StatementParser.parseDate(cell(row, mapping.date))?.at,
            reference: cell(row, mapping.reference).isEmpty
                ? null
                : cell(row, mapping.reference),
          ),
    ];
  }

  Future<PayoutImportResult> importPayouts(
    String channelId,
    List<ParsedPayout> payouts, {
    int skipped = 0,
    String? fileName,
  }) async {
    final db = await database.database;
    var added = 0;
    var duplicates = 0;
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      for (final p in payouts) {
        final inserted = await txn.insert('channel_payouts', {
          'id': _uuid.v4(),
          'channel_id': channelId,
          'external_order_id': p.orderId,
          'paid_on': p.paidOn?.toIso8601String(),
          'gross_cents': p.grossCents,
          'net_cents': p.netCents,
          'reference': p.reference,
          'file_name': fileName,
          'fingerprint':
              '$channelId|${p.orderId}|${p.netCents}|'
              '${p.paidOn?.toIso8601String() ?? ''}|${p.reference ?? ''}',
          'imported_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (inserted == 0) {
          duplicates++;
        } else {
          added++;
        }
      }
    });
    return PayoutImportResult(
      added: added,
      duplicates: duplicates,
      skipped: skipped,
    );
  }

  Future<void> deletePayout(String id) async {
    final db = await database.database;
    await db.delete('channel_payouts', where: 'id = ?', whereArgs: [id]);
  }

  /// Online orders billed in [from, to) with what was paid for them, and
  /// payouts (any date) for orders the app has no bill for.
  Future<PayoutReport> report({
    required DateTime from,
    required DateTime to,
    String? channelId,
    DateTime? now,
  }) async {
    final db = await database.database;
    final today = now ?? DateTime.now();
    final channels = {
      for (final row in await db.query('sales_channels'))
        row.stringOf('id'): SalesChannel.fromRow(row),
    };
    final sales = await db.rawQuery(
      '''
      SELECT s.id, s.invoice_number, s.created_at, s.subtotal_cents,
             s.channel_id, s.external_order_id,
             COALESCE(SUM(cp.net_cents), 0) AS received,
             COUNT(cp.id) AS payments
      FROM sales s
      LEFT JOIN channel_payouts cp
        ON cp.channel_id = s.channel_id
       AND cp.external_order_id = s.external_order_id
      WHERE s.channel_id IS NOT NULL AND s.status != 'voided'
        AND s.created_at >= ? AND s.created_at < ?
        ${channelId == null ? '' : 'AND s.channel_id = ?'}
      GROUP BY s.id
      ORDER BY s.created_at
      ''',
      [from.toIso8601String(), to.toIso8601String(), ?channelId],
    );
    final rows = <PayoutRow>[];
    for (final sale in sales) {
      final channel =
          channels[sale.stringOf('channel_id')] ??
          SalesChannel(
            id: sale.stringOf('channel_id'),
            name: sale.stringOf('channel_id'),
          );
      final billed = sale.intOf('subtotal_cents');
      final expected = channel.estimate(billed);
      final received = sale.intOf('received');
      final count = sale.intOf('payments');
      final orderedAt = sale.dateOf('created_at');
      final PayoutStatus status;
      if (count == 0) {
        final dueBy = orderedAt.add(Duration(days: channel.payoutDays));
        status = today.isAfter(dueBy) ? PayoutStatus.overdue : PayoutStatus.due;
      } else if ((received - expected.netCents).abs() <= toleranceCents) {
        status = PayoutStatus.paid;
      } else {
        status = received < expected.netCents
            ? PayoutStatus.short
            : PayoutStatus.over;
      }
      rows.add(
        PayoutRow(
          saleId: sale.stringOf('id'),
          invoiceNumber: sale.stringOf('invoice_number'),
          channelId: channel.id,
          channelName: channel.name,
          externalOrderId: sale.stringOf('external_order_id'),
          orderedAt: orderedAt,
          billedCents: billed,
          expected: expected,
          receivedCents: received,
          paymentCount: count,
          status: status,
        ),
      );
    }

    final orphans = await db.rawQuery(
      '''
      SELECT cp.*
      FROM channel_payouts cp
      WHERE NOT EXISTS (
        SELECT 1 FROM sales s
        WHERE s.channel_id = cp.channel_id
          AND s.external_order_id = cp.external_order_id
          AND s.status != 'voided')
        ${channelId == null ? '' : 'AND cp.channel_id = ?'}
      ORDER BY cp.paid_on, cp.external_order_id
      ''',
      [?channelId],
    );
    return PayoutReport(
      rows: rows,
      unmatched: [
        for (final row in orphans)
          UnmatchedPayout(
            id: row.stringOf('id'),
            channelName:
                channels[row.stringOf('channel_id')]?.name ??
                row.stringOf('channel_id'),
            externalOrderId: row.stringOf('external_order_id'),
            netCents: row.intOf('net_cents'),
            paidOn: row.dateOrNull('paid_on'),
          ),
      ],
    );
  }
}
