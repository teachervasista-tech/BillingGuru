import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/database/row_reader.dart';
import '../../../../core/tax/gst.dart';

/// One month of outward supplies, laid out like the GST offline tool's
/// GSTR-1 CSV templates.
class Gstr1Report {
  const Gstr1Report({
    required this.month,
    required this.b2b,
    required this.b2cs,
    required this.cdnr,
    required this.hsnB2b,
    required this.hsnB2c,
    required this.docs,
    required this.totals,
    this.eco = const [],
  });

  /// First day of the month covered.
  final DateTime month;
  final List<List<Object?>> b2b;
  final List<List<Object?>> b2cs;
  final List<List<Object?>> cdnr;
  final List<List<Object?>> hsnB2b;
  final List<List<Object?>> hsnB2c;
  final List<List<Object?>> docs;
  final Gstr1Totals totals;

  /// Table 14: food sold through apps that pay its GST (section 9(5)).
  final List<List<Object?>> eco;

  static const b2bHeader = [
    'GSTIN/UIN of Recipient',
    'Receiver Name',
    'Invoice Number',
    'Invoice date',
    'Invoice Value',
    'Place Of Supply',
    'Reverse Charge',
    'Applicable % of Tax Rate',
    'Invoice Type',
    'E-Commerce GSTIN',
    'Rate',
    'Taxable Value',
    'Cess Amount',
  ];
  static const b2csHeader = [
    'Type',
    'Place Of Supply',
    'Rate',
    'Applicable % of Tax Rate',
    'Taxable Value',
    'Cess Amount',
    'E-Commerce GSTIN',
  ];
  static const cdnrHeader = [
    'GSTIN/UIN of Recipient',
    'Receiver Name',
    'Note Number',
    'Note Date',
    'Note Type',
    'Place Of Supply',
    'Reverse Charge',
    'Note Supply Type',
    'Note Value',
    'Applicable % of Tax Rate',
    'Rate',
    'Taxable Value',
    'Cess Amount',
  ];
  static const hsnHeader = [
    'HSN',
    'Description',
    'UQC',
    'Total Quantity',
    'Total Value',
    'Rate',
    'Taxable Value',
    'Integrated Tax Amount',
    'Central Tax Amount',
    'State/UT Tax Amount',
    'Cess Amount',
  ];
  static const ecoHeader = [
    'Nature of Supply',
    'GSTIN of E-Commerce Operator',
    'E-Commerce Operator Name',
    'Net value of supplies',
    'Integrated tax',
    'Central tax',
    'State/UT tax',
    'Cess',
  ];
  static const ecoNature = 'Liable to pay tax u/s 9(5)';
  static const docsHeader = [
    'Nature of Document',
    'Sr. No. From',
    'Sr. No. To',
    'Total Number',
    'Cancelled',
  ];

  /// `GSTR1_<GSTIN>_<MMYYYY>.zip` holding one CSV per section.
  List<int> toZip() {
    final archive = Archive();
    void add(String name, List<String> header, List<List<Object?>> rows) {
      final bytes = utf8.encode(_csv([header, ...rows]));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('b2b.csv', b2bHeader, b2b);
    add('b2cs.csv', b2csHeader, b2cs);
    add('cdnr.csv', cdnrHeader, cdnr);
    add('hsn_b2b.csv', hsnHeader, hsnB2b);
    add('hsn_b2c.csv', hsnHeader, hsnB2c);
    add('docs.csv', docsHeader, docs);
    if (eco.isNotEmpty) add('eco_9_5.csv', ecoHeader, eco);
    return ZipEncoder().encode(archive);
  }

  static String _csv(List<List<Object?>> rows) {
    String cell(Object? value) {
      final text = value?.toString() ?? '';
      return text.contains(RegExp('[,"\r\n]'))
          ? '"${text.replaceAll('"', '""')}"'
          : text;
    }

    return rows.map((row) => row.map(cell).join(',')).join('\r\n');
  }
}

/// Month totals shown on screen.
class Gstr1Totals {
  const Gstr1Totals({
    this.invoices = 0,
    this.cancelled = 0,
    this.creditNotes = 0,
    this.taxableCents = 0,
    this.cgstCents = 0,
    this.sgstCents = 0,
    this.igstCents = 0,
    this.cessCents = 0,
    this.ecoTaxableCents = 0,
  });

  final int invoices;
  final int cancelled;
  final int creditNotes;

  /// Net of credit notes.
  final int taxableCents;
  final int cgstCents;
  final int sgstCents;
  final int igstCents;
  final int cessCents;

  /// Of [taxableCents]: sold through apps that pay the GST (no tax here).
  final int ecoTaxableCents;

  int get taxCents => cgstCents + sgstCents + igstCents + cessCents;
}

class _Acc {
  int qty = 0;
  int value = 0;
  int taxable = 0;
  int cgst = 0;
  int sgst = 0;
  int igst = 0;
  int cess = 0;

  void add({
    int qty = 0,
    required int value,
    required int taxable,
    required int cgst,
    required int sgst,
    required int igst,
    required int cess,
    int sign = 1,
  }) {
    this.qty += sign * qty;
    this.value += sign * value;
    this.taxable += sign * taxable;
    this.cgst += sign * cgst;
    this.sgst += sign * sgst;
    this.igst += sign * igst;
    this.cess += sign * cess;
  }
}

class Gstr1Service {
  Gstr1Service({required this.database});

  final AppDatabase database;

  static String _amount(int cents) => (cents / 100).toStringAsFixed(2);
  static String _rate(int bp) =>
      bp % 100 == 0 ? '${bp ~/ 100}' : (bp / 100).toStringAsFixed(2);
  static final _date = DateFormat('dd-MMM-yy');

  static String _pos(String? code) {
    final c = (code ?? '').padLeft(2, '0');
    return '$c-${gstStates[c] ?? ''}';
  }

  /// Services (SAC, chapter 99) are reported without a unit.
  static String _uqc(String hsn) => hsn.startsWith('99') ? 'NA' : 'NOS-NUMBERS';

  Future<Gstr1Report> build(DateTime anyDayInMonth) async {
    final db = await database.database;
    final start = DateTime(anyDayInMonth.year, anyDayInMonth.month);
    final end = DateTime(anyDayInMonth.year, anyDayInMonth.month + 1);
    final range = [start.toIso8601String(), end.toIso8601String()];

    // Invoices issued this month (voided ones only count as cancelled).
    final sales = await db.rawQuery('''
      SELECT id, invoice_number, created_at, total_cents, status, buyer_gstin,
             buyer_name, place_of_supply, supply_type, eco_pays_gst,
             eco_gstin, channel_name
      FROM sales
      WHERE document_type = 'tax_invoice'
        AND created_at >= ? AND created_at < ?
      ORDER BY created_at, invoice_number
    ''', range);
    final items = await db.rawQuery('''
      SELECT si.*, p.name AS product_name
      FROM sale_items si
      INNER JOIN sales s ON s.id = si.sale_id
      LEFT JOIN products p ON p.id = si.product_id
      WHERE s.document_type = 'tax_invoice' AND s.status != 'voided'
        AND s.created_at >= ? AND s.created_at < ?
    ''', range);
    final itemsBySale = <String, List<Map<String, Object?>>>{};
    for (final item in items) {
      itemsBySale.putIfAbsent(item.stringOf('sale_id'), () => []).add(item);
    }

    // Credit notes issued this month, on invoices that were not voided.
    final returnLines = await db.rawQuery('''
      SELECT r.id AS return_id, r.credit_note_number, r.created_at,
             r.refund_cents, ri.quantity AS returned, si.quantity,
             si.gst_rate_bp, si.hsn_sac, si.taxable_cents, si.cgst_cents,
             si.sgst_cents, si.igst_cents, si.cess_cents,
             s.buyer_gstin, s.buyer_name, s.place_of_supply,
             s.eco_pays_gst, s.eco_gstin, s.channel_name,
             p.name AS product_name
      FROM sale_returns r
      INNER JOIN sale_return_items ri ON ri.return_id = r.id
      INNER JOIN sale_items si ON si.id = ri.sale_item_id
      INNER JOIN sales s ON s.id = r.sale_id
      LEFT JOIN products p ON p.id = si.product_id
      WHERE r.credit_note_number IS NOT NULL AND s.status != 'voided'
        AND r.created_at >= ? AND r.created_at < ?
      ORDER BY r.created_at, r.credit_note_number
    ''', range);

    final b2b = <List<Object?>>[];
    final b2cs = <String, _Acc>{};
    final hsnB2b = <String, _Acc>{};
    final hsnB2c = <String, _Acc>{};
    final hsnNames = <String, String>{};
    // Table 14 (9(5)): app GSTIN | app name.
    final eco = <String, _Acc>{};
    final total = _Acc();
    var invoices = 0;
    var cancelled = 0;

    for (final sale in sales) {
      if (sale.stringOf('status') == 'voided') {
        cancelled++;
        continue;
      }
      invoices++;
      final saleItems = itemsBySale[sale.stringOf('id')] ?? const [];
      final buyer = sale.stringOrNull('buyer_gstin');
      final ecoKey = sale.intOf('eco_pays_gst') == 1
          ? '${sale.stringOf('eco_gstin')}|${sale.stringOf('channel_name')}'
          : null;
      final byRate = <int, _Acc>{};
      for (final item in saleItems) {
        final rate = item.intOf('gst_rate_bp');
        final line = (
          taxable: item.intOf('taxable_cents'),
          cgst: item.intOf('cgst_cents'),
          sgst: item.intOf('sgst_cents'),
          igst: item.intOf('igst_cents'),
          cess: item.intOf('cess_cents'),
        );
        final value =
            line.taxable + line.cgst + line.sgst + line.igst + line.cess;
        void into(_Acc acc) => acc.add(
          qty: item.intOf('quantity'),
          value: value,
          taxable: line.taxable,
          cgst: line.cgst,
          sgst: line.sgst,
          igst: line.igst,
          cess: line.cess,
        );
        into(byRate.putIfAbsent(rate, _Acc.new));
        into(total);
        final hsn = item.stringOf('hsn_sac');
        final key = '$hsn|$rate';
        hsnNames.putIfAbsent(key, () => item.stringOf('product_name'));
        into((buyer != null ? hsnB2b : hsnB2c).putIfAbsent(key, _Acc.new));
        if (ecoKey != null) {
          into(eco.putIfAbsent(ecoKey, _Acc.new));
        } else if (buyer == null) {
          into(
            b2cs.putIfAbsent(
              '${sale.stringOf('place_of_supply')}|$rate',
              _Acc.new,
            ),
          );
        }
      }
      if (buyer != null) {
        for (final entry in byRate.entries) {
          b2b.add([
            buyer,
            sale.stringOf('buyer_name'),
            sale.stringOf('invoice_number'),
            _date.format(sale.dateOf('created_at')),
            _amount(sale.intOf('total_cents')),
            _pos(sale.stringOrNull('place_of_supply')),
            'N',
            '',
            'Regular B2B',
            '',
            _rate(entry.key),
            _amount(entry.value.taxable),
            _amount(entry.value.cess),
          ]);
        }
      }
    }

    // Credit notes: B2B ones are listed; B2C ones reduce B2CS and HSN.
    final cdnr = <List<Object?>>[];
    final notes =
        <String, ({Map<String, Object?> first, Map<int, _Acc> rates})>{};
    for (final line in returnLines) {
      final qty = line.intOf('returned');
      final of = line.intOf('quantity');
      int share(String column) =>
          of == 0 ? 0 : (line.intOf(column) * qty / of).round();
      final part = (
        taxable: share('taxable_cents'),
        cgst: share('cgst_cents'),
        sgst: share('sgst_cents'),
        igst: share('igst_cents'),
        cess: share('cess_cents'),
      );
      final value =
          part.taxable + part.cgst + part.sgst + part.igst + part.cess;
      final rate = line.intOf('gst_rate_bp');
      void from(_Acc acc) => acc.add(
        qty: qty,
        value: value,
        taxable: part.taxable,
        cgst: part.cgst,
        sgst: part.sgst,
        igst: part.igst,
        cess: part.cess,
        sign: -1,
      );
      from(total);
      final buyer = line.stringOrNull('buyer_gstin');
      final hsnKey = '${line.stringOf('hsn_sac')}|$rate';
      hsnNames.putIfAbsent(hsnKey, () => line.stringOf('product_name'));
      from((buyer != null ? hsnB2b : hsnB2c).putIfAbsent(hsnKey, _Acc.new));
      if (line.intOf('eco_pays_gst') == 1) {
        from(
          eco.putIfAbsent(
            '${line.stringOf('eco_gstin')}|${line.stringOf('channel_name')}',
            _Acc.new,
          ),
        );
      } else if (buyer == null) {
        from(
          b2cs.putIfAbsent(
            '${line.stringOf('place_of_supply')}|$rate',
            _Acc.new,
          ),
        );
      } else {
        final note = notes.putIfAbsent(
          line.stringOf('return_id'),
          () => (first: line, rates: {}),
        );
        note.rates
            .putIfAbsent(rate, _Acc.new)
            .add(
              value: value,
              taxable: part.taxable,
              cgst: part.cgst,
              sgst: part.sgst,
              igst: part.igst,
              cess: part.cess,
            );
      }
    }
    for (final note in notes.values) {
      final first = note.first;
      for (final entry in note.rates.entries) {
        cdnr.add([
          first.stringOf('buyer_gstin'),
          first.stringOf('buyer_name'),
          first.stringOf('credit_note_number'),
          _date.format(first.dateOf('created_at')),
          'C',
          _pos(first.stringOrNull('place_of_supply')),
          'N',
          'Regular B2B',
          _amount(first.intOf('refund_cents')),
          '',
          _rate(entry.key),
          _amount(entry.value.taxable),
          _amount(entry.value.cess),
        ]);
      }
    }

    List<List<Object?>> hsnRows(Map<String, _Acc> map) {
      final keys = map.keys.toList()..sort();
      return [
        for (final key in keys)
          if (map[key]!.value != 0 || map[key]!.qty != 0)
            () {
              final acc = map[key]!;
              final [hsn, rate] = key.split('|');
              return [
                hsn,
                hsnNames[key] ?? '',
                _uqc(hsn),
                acc.qty,
                _amount(acc.value),
                _rate(int.parse(rate)),
                _amount(acc.taxable),
                _amount(acc.igst),
                _amount(acc.cgst),
                _amount(acc.sgst),
                _amount(acc.cess),
              ];
            }(),
      ];
    }

    final b2csKeys = b2cs.keys.toList()..sort();
    final b2csRows = [
      for (final key in b2csKeys)
        if (b2cs[key]!.taxable != 0)
          () {
            final [pos, rate] = key.split('|');
            return <Object?>[
              'OE',
              _pos(pos),
              _rate(int.parse(rate)),
              '',
              _amount(b2cs[key]!.taxable),
              _amount(b2cs[key]!.cess),
              '',
            ];
          }(),
    ];

    final docs = <List<Object?>>[
      ...await _series(db, range, invoicesTable: true),
      ...await _series(db, range, invoicesTable: false),
    ];
    final creditNotes = await db.rawQuery('''
      SELECT COUNT(*) AS n FROM sale_returns
      WHERE credit_note_number IS NOT NULL AND created_at >= ? AND created_at < ?
    ''', range);

    final ecoKeys = eco.keys.toList()..sort();
    final ecoRows = [
      for (final key in ecoKeys)
        if (eco[key]!.taxable != 0)
          () {
            final [gstin, name] = key.split('|');
            final acc = eco[key]!;
            return <Object?>[
              Gstr1Report.ecoNature,
              gstin,
              name,
              _amount(acc.taxable),
              _amount(acc.igst),
              _amount(acc.cgst),
              _amount(acc.sgst),
              _amount(acc.cess),
            ];
          }(),
    ];

    return Gstr1Report(
      month: start,
      eco: ecoRows,
      b2b: b2b,
      b2cs: b2csRows,
      cdnr: cdnr,
      hsnB2b: hsnRows(hsnB2b),
      hsnB2c: hsnRows(hsnB2c),
      docs: docs,
      totals: Gstr1Totals(
        invoices: invoices,
        cancelled: cancelled,
        creditNotes: creditNotes.first.intOf('n'),
        taxableCents: total.taxable,
        cgstCents: total.cgst,
        sgstCents: total.sgst,
        igstCents: total.igst,
        cessCents: total.cess,
        ecoTaxableCents: eco.values.fold(0, (s, a) => s + a.taxable),
      ),
    );
  }

  /// Document summary rows: one per number series (prefix before the
  /// counter, e.g. `KP2627-` and `M1-KP2627-`).
  Future<List<List<Object?>>> _series(
    DatabaseExecutor db,
    List<String> range, {
    required bool invoicesTable,
  }) async {
    final rows = invoicesTable
        ? await db.rawQuery('''
            SELECT invoice_number AS number, status = 'voided' AS cancelled
            FROM sales
            WHERE document_type = 'tax_invoice'
              AND created_at >= ? AND created_at < ?
          ''', range)
        : await db.rawQuery('''
            SELECT credit_note_number AS number, 0 AS cancelled
            FROM sale_returns
            WHERE credit_note_number IS NOT NULL
              AND created_at >= ? AND created_at < ?
          ''', range);
    final groups = <String, List<({int seq, String number, bool cancelled})>>{};
    for (final row in rows) {
      final number = row.stringOf('number');
      final match = RegExp(r'^(.*?)(\d+)$').firstMatch(number);
      final prefix = match?.group(1) ?? number;
      final seq = int.tryParse(match?.group(2) ?? '') ?? 0;
      groups.putIfAbsent(prefix, () => []).add((
        seq: seq,
        number: number,
        cancelled: row.intOf('cancelled') != 0,
      ));
    }
    final nature = invoicesTable
        ? 'Invoices for outward supply'
        : 'Credit Note';
    final prefixes = groups.keys.toList()..sort();
    return [
      for (final prefix in prefixes)
        () {
          final list = groups[prefix]!..sort((a, b) => a.seq.compareTo(b.seq));
          return <Object?>[
            nature,
            list.first.number,
            list.last.number,
            list.length,
            list.where((d) => d.cancelled).length,
          ];
        }(),
    ];
  }
}
