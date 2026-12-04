import 'dart:convert';
import 'dart:typed_data';

import '../../products/data/services/xlsx_reader.dart';

/// Which spreadsheet columns hold what. -1 = not present.
class StatementMapping {
  const StatementMapping({
    required this.date,
    this.time = -1,
    this.amount = -1,
    this.credit = -1,
    this.reference = -1,
    this.description = -1,
    this.headerRow = 0,
  });

  final int date;
  final int time;

  /// Signed amount column (negative or "Dr" = money out).
  final int amount;

  /// Credit / deposit column; used instead of [amount] when set.
  final int credit;
  final int reference;
  final int description;

  /// Index of the header row; data starts below it.
  final int headerRow;

  bool get isUsable => date >= 0 && (amount >= 0 || credit >= 0);

  StatementMapping copyWith({
    int? date,
    int? time,
    int? amount,
    int? credit,
    int? reference,
    int? description,
  }) => StatementMapping(
    date: date ?? this.date,
    time: time ?? this.time,
    amount: amount ?? this.amount,
    credit: credit ?? this.credit,
    reference: reference ?? this.reference,
    description: description ?? this.description,
    headerRow: headerRow,
  );

  /// Guesses columns from the header row: the first row (within the first
  /// 30) that has a date column and an amount or credit column. Banks often
  /// put account details above the table.
  static StatementMapping guess(List<List<String>> rows) {
    String norm(String text) =>
        text.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    int find(
      List<String> header,
      List<String> keys, {
      List<String> not = const [],
    }) {
      for (final key in keys) {
        for (var i = 0; i < header.length; i++) {
          final h = header[i];
          if (h.contains(key) && !not.any(h.contains)) return i;
        }
      }
      return -1;
    }

    for (var r = 0; r < rows.length && r < 30; r++) {
      final header = rows[r].map(norm).toList();
      final date = find(
        header,
        ['transactiondate', 'txndate', 'trandate', 'date'],
        not: ['valuedate', 'settlementdate', 'update'],
      );
      final fallbackDate = date >= 0
          ? date
          : find(header, ['valuedate', 'date']);
      final credit = find(header, [
        'credit',
        'deposit',
        'cramount',
        'amountcr',
      ]);
      final amount = find(
        header,
        ['transactionamount', 'txnamount', 'netamount', 'amount', 'settled'],
        not: ['debit', 'withdraw', 'balance', 'fee', 'commission', 'tax'],
      );
      if (fallbackDate < 0 || (credit < 0 && amount < 0)) continue;
      return StatementMapping(
        headerRow: r,
        date: fallbackDate,
        time: find(header, ['time'], not: ['datetime']),
        credit: credit,
        amount: credit >= 0 ? -1 : amount,
        reference: find(header, [
          'utr',
          'rrn',
          'upitransactionid',
          'upiref',
          'bankreference',
          'referenceno',
          'refno',
          'reference',
          'chq',
          'approval',
          'authcode',
          'transactionid',
          'txnid',
          'orderid',
        ]),
        description: find(header, [
          'narration',
          'description',
          'particulars',
          'remarks',
          'details',
          'payer',
          'customer',
        ]),
      );
    }
    return const StatementMapping(date: -1);
  }
}

class StatementLine {
  const StatementLine({
    required this.at,
    required this.hasTime,
    required this.amountCents,
    this.reference,
    this.description,
  });

  final DateTime at;
  final bool hasTime;
  final int amountCents;
  final String? reference;
  final String? description;

  /// Same line imported twice (e.g. overlapping statements) is skipped.
  String get fingerprint =>
      '${at.toIso8601String()}|$amountCents|${reference ?? ''}|'
      '${description ?? ''}';
}

class ParsedStatement {
  const ParsedStatement({
    required this.lines,
    required this.skipped,
    required this.errors,
  });

  final List<StatementLine> lines;
  final int skipped;
  final List<String> errors;
}

abstract final class StatementParser {
  /// Rows of a CSV or XLSX file.
  static List<List<String>> readRows(Uint8List bytes, String fileName) {
    if (fileName.toLowerCase().endsWith('.xlsx')) {
      return readFirstWorksheet(bytes);
    }
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('﻿')) text = text.substring(1);
    return parseCsv(text);
  }

  /// RFC 4180 CSV; also accepts `;` or tab when the first line has no comma.
  static List<List<String>> parseCsv(String text) {
    final firstLine = text.split('\n').first;
    final separator = firstLine.contains(',')
        ? ','
        : firstLine.contains(';')
        ? ';'
        : firstLine.contains('\t')
        ? '\t'
        : ',';
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quoted) {
        if (c == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          cell.write(c);
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == separator) {
        row.add(cell.toString().trim());
        cell.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(cell.toString().trim());
        cell.clear();
        if (row.any((v) => v.isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(c);
      }
    }
    row.add(cell.toString().trim());
    if (row.any((v) => v.isNotEmpty)) rows.add(row);
    return rows;
  }

  static ParsedStatement parse(
    List<List<String>> rows,
    StatementMapping mapping,
  ) {
    final lines = <StatementLine>[];
    final errors = <String>[];
    var skipped = 0;
    String cell(List<String> row, int col) =>
        col >= 0 && col < row.length ? row[col].trim() : '';

    for (var i = mapping.headerRow + 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((v) => v.trim().isEmpty)) continue;
      final amountText = mapping.credit >= 0
          ? cell(row, mapping.credit)
          : cell(row, mapping.amount);
      final amount = parseAmount(amountText);
      if (amount == null || amount <= 0) {
        skipped++;
        continue;
      }
      final dateText = cell(row, mapping.date);
      final timeText = cell(row, mapping.time);
      final parsed = parseDate(
        timeText.isEmpty ? dateText : '$dateText $timeText',
      );
      if (parsed == null) {
        // Totals and footer rows have an amount but no date.
        if (dateText.isEmpty) {
          skipped++;
        } else {
          errors.add('Row ${i + 1}: could not read the date "$dateText".');
        }
        continue;
      }
      String? text(int col) {
        final value = cell(row, col);
        return value.isEmpty ? null : value;
      }

      lines.add(
        StatementLine(
          at: parsed.at,
          hasTime: parsed.hasTime,
          amountCents: amount,
          reference: text(mapping.reference),
          description: text(mapping.description),
        ),
      );
    }
    return ParsedStatement(lines: lines, skipped: skipped, errors: errors);
  }

  /// `1,234.50`, `₹ 1,234.50 Cr`, `(250.00)`, `-250`, `250 Dr` → paise
  /// (money out is negative). Null when there is no number.
  static int? parseAmount(String text) {
    var value = text.trim();
    if (value.isEmpty) return null;
    var negative = false;
    final lower = value.toLowerCase();
    if (lower.endsWith('dr') || lower.endsWith('debit')) negative = true;
    if (value.startsWith('(') && value.endsWith(')')) negative = true;
    if (value.contains('-')) negative = true;
    value = value.replaceAll(RegExp(r'[^0-9.]'), '');
    if (value.isEmpty) return null;
    final number = double.tryParse(value);
    if (number == null) return null;
    final cents = (number * 100).round();
    return negative ? -cents : cents;
  }

  static const _months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  /// Day-first dates as used in India, ISO dates, `12-Nov-2026`,
  /// `Nov 12, 2026`, optional `HH:mm[:ss] [AM|PM]`, and Excel serial
  /// numbers.
  static ({DateTime at, bool hasTime})? parseDate(String text) {
    final value = text.trim();
    if (value.isEmpty) return null;

    final serial = double.tryParse(value);
    if (serial != null) {
      if (serial < 20000 || serial > 80000) return null;
      final days = serial.floor();
      final seconds = ((serial - days) * 86400).round();
      return (
        at: DateTime(1899, 12, 30).add(Duration(days: days, seconds: seconds)),
        hasTime: seconds != 0,
      );
    }

    int hour = 0, minute = 0, second = 0;
    var hasTime = false;
    final time = RegExp(
      r'(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?\s*([AaPp][Mm])?',
    ).firstMatch(value);
    var datePart = value;
    if (time != null) {
      hasTime = true;
      hour = int.parse(time.group(1)!);
      minute = int.parse(time.group(2)!);
      second = int.tryParse(time.group(3) ?? '') ?? 0;
      final ampm = time.group(4)?.toLowerCase();
      if (ampm == 'pm' && hour < 12) hour += 12;
      if (ampm == 'am' && hour == 12) hour = 0;
      datePart = value.replaceRange(time.start, time.end, ' ');
    }
    datePart = datePart.replaceAll('T', ' ').trim();

    int year(String y) {
      final n = int.parse(y);
      return y.length == 2 ? 2000 + n : n;
    }

    DateTime? build(int y, int m, int d) {
      if (m < 1 || m > 12 || d < 1 || d > 31) return null;
      final date = DateTime(y, m, d, hour, minute, second);
      return date.month == m ? date : null;
    }

    DateTime? date;
    final iso = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})')
        .firstMatch(datePart);
    final dmy = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})')
        .firstMatch(datePart);
    final dMonY = RegExp(r'^(\d{1,2})[-/ .]([A-Za-z]{3,9})[-/ .,]*(\d{2,4})')
        .firstMatch(datePart);
    final monDY = RegExp(r'^([A-Za-z]{3,9})[ .-]+(\d{1,2}),?[ .-]+(\d{2,4})')
        .firstMatch(datePart);
    if (iso != null) {
      date = build(
        int.parse(iso.group(1)!),
        int.parse(iso.group(2)!),
        int.parse(iso.group(3)!),
      );
    } else if (dmy != null) {
      date = build(
        year(dmy.group(3)!),
        int.parse(dmy.group(2)!),
        int.parse(dmy.group(1)!),
      );
    } else if (dMonY != null) {
      final month = _months[dMonY.group(2)!.substring(0, 3).toLowerCase()];
      if (month != null) {
        date = build(year(dMonY.group(3)!), month, int.parse(dMonY.group(1)!));
      }
    } else if (monDY != null) {
      final month = _months[monDY.group(1)!.substring(0, 3).toLowerCase()];
      if (month != null) {
        date = build(year(monDY.group(3)!), month, int.parse(monDY.group(2)!));
      }
    }
    return date == null ? null : (at: date, hasTime: hasTime);
  }
}
