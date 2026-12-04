import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../checkout/domain/payment.dart';
import 'statement_parser.dart';

/// Kind of statement imported: which app payments it can settle.
enum StatementSource {
  upi('UPI app or QR provider', {'upi', 'digital'}),
  card('Card machine settlement', {'card'}),
  bank('Bank account statement', {'upi', 'card', 'digital'});

  const StatementSource(this.label, this.methods);

  final String label;

  /// [PaymentMethod] names this statement's lines can match.
  final Set<String> methods;

  static StatementSource parse(String? value) =>
      values.firstWhere((s) => s.name == value, orElse: () => bank);
}

/// A non-cash payment taken in the app.
class AppPayment {
  const AppPayment({
    required this.id,
    required this.saleId,
    required this.invoiceNumber,
    required this.method,
    required this.amountCents,
    required this.at,
    this.reference,
    this.lineId,
  });

  final String id;
  final String saleId;
  final String invoiceNumber;
  final String method;
  final int amountCents;
  final DateTime at;
  final String? reference;

  /// Statement line it is matched to.
  final String? lineId;

  bool get isMatched => lineId != null;
}

/// A credit on an imported statement.
class SettlementLine {
  const SettlementLine({
    required this.id,
    required this.source,
    required this.at,
    required this.hasTime,
    required this.amountCents,
    this.reference,
    this.description,
    this.matchedCents = 0,
    this.matchedCount = 0,
    this.matchType,
  });

  final String id;
  final StatementSource source;
  final DateTime at;
  final bool hasTime;
  final int amountCents;
  final String? reference;
  final String? description;

  /// Total of the app payments matched to it (card batches: many).
  final int matchedCents;
  final int matchedCount;
  final String? matchType;

  bool get isMatched => matchedCount > 0;

  /// Fees or a short settlement show up as a difference.
  int get differenceCents => amountCents - matchedCents;
}

class MethodReconciliation {
  const MethodReconciliation({
    required this.method,
    required this.appCents,
    required this.matchedCents,
    required this.unmatchedCount,
  });

  final String method;
  final int appCents;
  final int matchedCents;
  final int unmatchedCount;

  int get unmatchedCents => appCents - matchedCents;
}

class ImportResult {
  const ImportResult({
    required this.added,
    required this.duplicates,
    required this.skipped,
    required this.errors,
  });

  final int added;
  final int duplicates;

  /// Debits and empty rows.
  final int skipped;
  final List<String> errors;
}

class ReconciliationService {
  ReconciliationService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  /// Methods that can appear on a statement (cash never does).
  static final reconciledMethods = [
    PaymentMethod.upi.name,
    PaymentMethod.card.name,
    PaymentMethod.digital.name,
  ];

  Future<ImportResult> importStatement(
    ParsedStatement parsed, {
    required StatementSource source,
    String? fileName,
  }) async {
    final db = await database.database;
    var added = 0;
    var duplicates = 0;
    await db.transaction((txn) async {
      final batchId = _uuid.v4();
      await txn.insert('settlement_batches', {
        'id': batchId,
        'source': source.name,
        'method': source.name,
        'file_name': fileName,
        'imported_at': DateTime.now().toIso8601String(),
      });
      for (final line in parsed.lines) {
        final inserted = await txn.insert('settlement_lines', {
          'id': _uuid.v4(),
          'batch_id': batchId,
          'method': source.name,
          'txn_at': line.at.toIso8601String(),
          'has_time': line.hasTime ? 1 : 0,
          'amount_cents': line.amountCents,
          'reference': line.reference,
          'description': line.description,
          'fingerprint': '${source.name}|${line.fingerprint}',
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (inserted == 0) {
          duplicates++;
        } else {
          added++;
        }
      }
      if (added == 0) {
        await txn.delete(
          'settlement_batches',
          where: 'id = ?',
          whereArgs: [batchId],
        );
      }
    });
    return ImportResult(
      added: added,
      duplicates: duplicates,
      skipped: parsed.skipped,
      errors: parsed.errors,
    );
  }

  /// Non-cash payments of bills made in [from, to) (voided bills left out).
  Future<List<AppPayment>> payments({
    required DateTime from,
    required DateTime to,
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database.database;
    final rows = await db.rawQuery(
      '''
      SELECT p.id, p.sale_id, p.invoice_number, p.method, p.amount_cents,
             p.created_at, p.reference, m.line_id
      FROM payment_lines p
      LEFT JOIN payment_matches m ON m.payment_id = p.id
      WHERE p.status != 'voided'
        AND p.method IN (${List.filled(reconciledMethods.length, '?').join(',')})
        AND p.created_at >= ? AND p.created_at < ?
      ORDER BY p.created_at
      ''',
      [...reconciledMethods, from.toIso8601String(), to.toIso8601String()],
    );
    return [
      for (final row in rows)
        AppPayment(
          id: row.stringOf('id'),
          saleId: row.stringOf('sale_id'),
          invoiceNumber: row.stringOf('invoice_number'),
          method: row.stringOf('method'),
          amountCents: row.intOf('amount_cents'),
          at: row.dateOf('created_at'),
          reference: row.stringOrNull('reference'),
          lineId: row.stringOrNull('line_id'),
        ),
    ];
  }

  /// Statement lines dated in [from, to).
  Future<List<SettlementLine>> lines({
    required DateTime from,
    required DateTime to,
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database.database;
    final rows = await db.rawQuery(
      '''
      SELECT l.*, COALESCE(SUM(p.amount_cents), 0) AS matched_cents,
             COUNT(m.payment_id) AS matched_count,
             MIN(m.match_type) AS match_type
      FROM settlement_lines l
      LEFT JOIN payment_matches m ON m.line_id = l.id
      LEFT JOIN payment_lines p ON p.id = m.payment_id
      WHERE l.txn_at >= ? AND l.txn_at < ?
      GROUP BY l.id
      ORDER BY l.txn_at
      ''',
      [from.toIso8601String(), to.toIso8601String()],
    );
    return [
      for (final row in rows)
        SettlementLine(
          id: row.stringOf('id'),
          source: StatementSource.parse(row.stringOf('method')),
          at: row.dateOf('txn_at'),
          hasTime: row.intOf('has_time') == 1,
          amountCents: row.intOf('amount_cents'),
          reference: row.stringOrNull('reference'),
          description: row.stringOrNull('description'),
          matchedCents: row.intOf('matched_cents'),
          matchedCount: row.intOf('matched_count'),
          matchType: row.stringOrNull('match_type'),
        ),
    ];
  }

  Future<void> match(
    List<String> paymentIds,
    String lineId, {
    String type = 'manual',
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await database.database;
    final now = DateTime.now().toIso8601String();
    for (final id in paymentIds) {
      await db.insert('payment_matches', {
        'payment_id': id,
        'line_id': lineId,
        'match_type': type,
        'matched_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> unmatchLine(String lineId) async {
    final db = await database.database;
    await db.delete(
      'payment_matches',
      where: 'line_id = ?',
      whereArgs: [lineId],
    );
  }

  Future<void> deleteLine(String lineId) async {
    final db = await database.database;
    await db.delete('settlement_lines', where: 'id = ?', whereArgs: [lineId]);
  }

  static String _digits(String? text) =>
      (text ?? '').replaceAll(RegExp(r'[^0-9A-Za-z]'), '').toUpperCase();

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Matches what can be matched without doubt; returns how many app
  /// payments were matched. Statements are looked at up to [settleDays]
  /// after [to], since money often arrives a day or two later.
  Future<int> autoMatch({
    required DateTime from,
    required DateTime to,
    Duration window = const Duration(hours: 3),
    int settleDays = 3,
  }) async {
    final db = await database.database;
    var matched = 0;
    await db.transaction((txn) async {
      final open = (await payments(
        from: from,
        to: to,
        executor: txn,
      )).where((p) => !p.isMatched).toList();
      final pending = (await lines(
        from: from,
        to: to.add(Duration(days: settleDays)),
        executor: txn,
      )).where((l) => !l.isMatched).toList();
      final used = <String>{};

      Future<void> take(
        SettlementLine line,
        List<AppPayment> chosen,
        String type,
      ) async {
        await match(
          [for (final p in chosen) p.id],
          line.id,
          type: type,
          executor: txn,
        );
        used.addAll(chosen.map((p) => p.id));
        matched += chosen.length;
      }

      bool fits(SettlementLine line, AppPayment p) =>
          !used.contains(p.id) && line.source.methods.contains(p.method);

      // 1. Same reference (UTR, RRN or approval code) and amount.
      final unmatchedLines = <SettlementLine>[];
      for (final line in pending) {
        final lineText = _digits(
          '${line.reference ?? ''} ${line.description ?? ''}',
        );
        final byRef = [
          for (final p in open)
            if (fits(line, p) &&
                p.amountCents == line.amountCents &&
                _digits(p.reference).length >= 4 &&
                lineText.contains(_digits(p.reference)))
              p,
        ];
        if (byRef.length == 1) {
          await take(line, byRef, 'reference');
        } else {
          unmatchedLines.add(line);
        }
      }

      // 2. Same amount at about the same time, with exactly one candidate
      //    on both sides.
      bool near(SettlementLine line, AppPayment p) => line.hasTime
          ? line.at.difference(p.at).abs() <= window
          : _sameDay(line.at, p.at);
      final candidates = {
        for (final line in unmatchedLines)
          line.id: [
            for (final p in open)
              if (fits(line, p) &&
                  p.amountCents == line.amountCents &&
                  near(line, p))
                p,
          ],
      };
      final claims = <String, int>{};
      for (final list in candidates.values) {
        for (final p in list) {
          claims[p.id] = (claims[p.id] ?? 0) + 1;
        }
      }
      final stillOpen = <SettlementLine>[];
      for (final line in unmatchedLines) {
        final list = candidates[line.id]!
            .where((p) => !used.contains(p.id))
            .toList();
        if (list.length == 1 && claims[list.single.id] == 1) {
          await take(line, list, 'amount');
        } else {
          stillOpen.add(line);
        }
      }

      // 3. Card settlements paid as one total per day.
      for (final line in stillOpen) {
        if (line.source != StatementSource.card &&
            line.source != StatementSource.bank) {
          continue;
        }
        for (var back = 0; back <= settleDays; back++) {
          final day = line.at.subtract(Duration(days: back));
          final batch = [
            for (final p in open)
              if (!used.contains(p.id) &&
                  p.method == PaymentMethod.card.name &&
                  _sameDay(p.at, day))
                p,
          ];
          if (batch.length > 1 &&
              batch.fold<int>(0, (s, p) => s + p.amountCents) ==
                  line.amountCents) {
            await take(line, batch, 'batch');
            break;
          }
        }
      }
    });
    return matched;
  }

  /// Per method: taken in the app vs. found on statements.
  Future<List<MethodReconciliation>> summary({
    required DateTime from,
    required DateTime to,
  }) async {
    final all = await payments(from: from, to: to);
    return [
      for (final method in reconciledMethods)
        if (all.any((p) => p.method == method))
          MethodReconciliation(
            method: method,
            appCents: all
                .where((p) => p.method == method)
                .fold(0, (s, p) => s + p.amountCents),
            matchedCents: all
                .where((p) => p.method == method && p.isMatched)
                .fold(0, (s, p) => s + p.amountCents),
            unmatchedCount: all
                .where((p) => p.method == method && !p.isMatched)
                .length,
          ),
    ];
  }
}
