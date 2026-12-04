import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../checkout/domain/payment.dart';
import '../data/reconciliation_service.dart';
import '../data/statement_parser.dart';
import 'payments_providers.dart';

/// Check UPI / card payments taken in the app against imported statements.
class ReconciliationTab extends ConsumerStatefulWidget {
  const ReconciliationTab({super.key});

  @override
  ConsumerState<ReconciliationTab> createState() => _ReconciliationTabState();
}

class _ReconciliationTabState extends ConsumerState<ReconciliationTab> {
  late DateTime _from;
  late DateTime _to; // exclusive
  bool _busy = false;

  static final _day = DateFormat('dd MMM yyyy');
  static final _time = DateFormat('dd MMM, HH:mm');

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _from = today.subtract(const Duration(days: 6));
    _to = today.add(const Duration(days: 1));
  }

  ({DateTime from, DateTime to}) get _range => (from: _from, to: _to);

  String _money(int cents) => CurrencyFormatter.formatCents(
    cents,
    currency: ref.read(currencyProvider),
  );

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _reload() => ref.invalidate(reconciliationProvider);

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
    } catch (error) {
      _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickPeriod() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: DateTimeRange(
        start: _from,
        end: _to.subtract(const Duration(days: 1)),
      ),
    );
    if (picked == null) return;
    setState(() {
      _from = picked.start;
      _to = DateTime(
        picked.end.year,
        picked.end.month,
        picked.end.day,
      ).add(const Duration(days: 1));
    });
  }

  Future<void> _autoMatch() => _run(() async {
    final count = await ref
        .read(reconciliationServiceProvider)
        .autoMatch(from: _from, to: _to);
    _reload();
    _message(
      count == 0
          ? 'Nothing new could be matched automatically.'
          : 'Matched $count payment(s).',
    );
  });

  Future<void> _import() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Statement', extensions: ['csv', 'xlsx']),
      ],
    );
    if (file == null) return;
    final rows = StatementParser.readRows(await file.readAsBytes(), file.name);
    if (rows.isEmpty) {
      _message('The file is empty.');
      return;
    }
    if (!mounted) return;
    final choice = await showDialog<_ImportChoice>(
      context: context,
      builder: (_) => StatementImportDialog(rows: rows, fileName: file.name),
    );
    if (choice == null) return;
    final parsed = StatementParser.parse(rows, choice.mapping);
    final service = ref.read(reconciliationServiceProvider);
    final result = await service.importStatement(
      parsed,
      source: choice.source,
      fileName: file.name,
    );
    var matched = 0;
    if (parsed.lines.isNotEmpty) {
      final dates = parsed.lines.map((l) => l.at).toList()..sort();
      final first = dates.first;
      final last = dates.last;
      matched = await service.autoMatch(
        from: DateTime(
          first.year,
          first.month,
          first.day,
        ).subtract(const Duration(days: 3)),
        to: DateTime(last.year, last.month, last.day + 1),
      );
    }
    _reload();
    _message(
      [
        'Imported ${result.added} line(s)',
        if (result.duplicates > 0) '${result.duplicates} already imported',
        if (result.errors.isNotEmpty) '${result.errors.length} unreadable',
        'matched $matched payment(s)',
      ].join(', '),
    );
  });

  Future<void> _matchLine(SettlementLine line) async {
    final service = ref.read(reconciliationServiceProvider);
    final candidates =
        (await service.payments(
              from: line.at.subtract(const Duration(days: 4)),
              to: line.at.add(const Duration(days: 1)),
            ))
            .where(
              (p) => !p.isMatched && line.source.methods.contains(p.method),
            )
            .toList();
    if (!mounted) return;
    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (_) =>
          ManualMatchDialog(line: line, candidates: candidates, money: _money),
    );
    if (chosen == null || chosen.isEmpty) return;
    await _run(() async {
      await service.match(chosen, line.id);
      _reload();
    });
  }

  Future<void> _lineAction(SettlementLine line, String action) =>
      _run(() async {
        final service = ref.read(reconciliationServiceProvider);
        if (action == 'unmatch') {
          await service.unmatchLine(line.id);
        } else if (action == 'delete') {
          await service.deleteLine(line.id);
        }
        _reload();
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final async = ref.watch(reconciliationProvider(_range));
    final data = async.value;

    final toolbar = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const Key('reconPeriodButton'),
          onPressed: _pickPeriod,
          icon: const Icon(Icons.date_range),
          label: Text(
            '${_day.format(_from)} – '
            '${_day.format(_to.subtract(const Duration(days: 1)))}',
          ),
        ),
        FilledButton.icon(
          key: const Key('importStatementButton'),
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.upload_file),
          label: const Text('Import statement'),
        ),
        OutlinedButton.icon(
          key: const Key('autoMatchButton'),
          onPressed: _busy ? null : _autoMatch,
          icon: const Icon(Icons.auto_fix_high),
          label: const Text('Auto-match'),
        ),
      ],
    );

    if (data == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          toolbar,
          const SizedBox(height: 16),
          if (async.hasError)
            Text('${async.error}')
          else
            const LinearProgressIndicator(),
        ],
      );
    }

    final openPayments = data.payments.where((p) => !p.isMatched).toList();
    final summary = SectionCard(
      title: 'Summary',
      description:
          'Card, UPI and other digital payments taken in the app, and how '
          'much of it was found on imported statements.',
      child: data.summary.isEmpty
          ? const Text('No card or UPI payments in this period.')
          : Column(
              children: [
                for (final m in data.summary)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      PaymentMethod.tryParse(m.method)?.label ?? m.method,
                    ),
                    subtitle: Text(
                      'Taken ${_money(m.appCents)} · '
                      'on statements ${_money(m.matchedCents)}',
                    ),
                    trailing: m.unmatchedCount == 0
                        ? Icon(
                            Icons.check_circle,
                            color: theme.colorScheme.primary,
                          )
                        : Text(
                            '${m.unmatchedCount} open\n'
                            '${_money(m.unmatchedCents)}',
                            textAlign: TextAlign.end,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                  ),
              ],
            ),
    );

    final lines = SectionCard(
      title: 'Statement lines',
      description: data.lines.isEmpty
          ? 'Import a statement from your bank, UPI app or card machine.'
          : 'Tap an open line to match it by hand.',
      child: Column(
        children: [
          for (final line in data.lines)
            ListTile(
              key: ValueKey('line-${line.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                line.isMatched ? Icons.link : Icons.link_off,
                color: line.isMatched
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
              title: Text(
                '${_money(line.amountCents)} · '
                '${line.hasTime ? _time.format(line.at) : _day.format(line.at)}',
              ),
              subtitle: Text(
                [
                  ?line.reference,
                  ?line.description,
                  if (line.isMatched)
                    '${line.matchedCount} bill(s), ${line.matchType}'
                        '${line.differenceCents == 0 ? '' : ', difference ${_money(line.differenceCents)}'}',
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: line.isMatched || _busy ? null : () => _matchLine(line),
              trailing: PopupMenuButton<String>(
                onSelected: (action) => _lineAction(line, action),
                itemBuilder: (_) => [
                  if (line.isMatched)
                    const PopupMenuItem(
                      value: 'unmatch',
                      child: Text('Unmatch'),
                    ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete line'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    final payments = SectionCard(
      title: 'Payments not on a statement',
      description: openPayments.isEmpty
          ? 'Every card and UPI payment in this period is matched.'
          : '${openPayments.length} payment(s), '
                '${_money(openPayments.fold(0, (s, p) => s + p.amountCents))}',
      child: Column(
        children: [
          for (final p in openPayments)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${_money(p.amountCents)} · ${p.invoiceNumber}'),
              subtitle: Text(
                [
                  PaymentMethod.tryParse(p.method)?.label ?? p.method,
                  _time.format(p.at),
                  ?p.reference,
                ].join(' · '),
              ),
            ),
        ],
      ),
    );

    return RefreshIndicator(
      onRefresh: () async => _reload(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              toolbar,
              const SizedBox(height: 16),
              summary,
              const SizedBox(height: 16),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: lines),
                    const SizedBox(width: 16),
                    Expanded(child: payments),
                  ],
                )
              else ...[
                lines,
                const SizedBox(height: 16),
                payments,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ImportChoice {
  const _ImportChoice(this.mapping, this.source);

  final StatementMapping mapping;
  final StatementSource source;
}

/// Pick the statement kind and which columns hold the date, amount and
/// reference; shows what would be imported.
class StatementImportDialog extends StatefulWidget {
  const StatementImportDialog({
    required this.rows,
    required this.fileName,
    super.key,
  });

  final List<List<String>> rows;
  final String fileName;

  @override
  State<StatementImportDialog> createState() => _StatementImportDialogState();
}

class _StatementImportDialogState extends State<StatementImportDialog> {
  late StatementMapping _mapping;
  late StatementSource _source;

  @override
  void initState() {
    super.initState();
    _mapping = StatementMapping.guess(widget.rows);
    final name = widget.fileName.toLowerCase();
    _source = ['upi', 'phonepe', 'paytm', 'gpay', 'bharatpe'].any(name.contains)
        ? StatementSource.upi
        : ['card', 'pos', 'pine', 'mswipe', 'settlement'].any(name.contains)
        ? StatementSource.card
        : StatementSource.bank;
  }

  List<String> get _headers {
    final row = _mapping.headerRow < widget.rows.length
        ? widget.rows[_mapping.headerRow]
        : const <String>[];
    final width = widget.rows.fold<int>(
      0,
      (w, r) => r.length > w ? r.length : w,
    );
    return [
      for (var i = 0; i < width; i++)
        i < row.length && row[i].trim().isNotEmpty
            ? row[i].trim()
            : 'Column ${i + 1}',
    ];
  }

  Widget _column(
    String label,
    int value,
    StatementMapping Function(int) update, {
    bool optional = true,
  }) {
    final headers = _headers;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: DropdownButtonFormField<int>(
        initialValue: value < headers.length ? value : -1,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem(
            value: -1,
            child: Text(optional ? '(none)' : '(choose)'),
          ),
          for (var i = 0; i < headers.length; i++)
            DropdownMenuItem(
              value: i,
              child: Text(headers[i], overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() => _mapping = update(v ?? -1)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _mapping.isUsable
        ? StatementParser.parse(widget.rows, _mapping)
        : null;
    final preview = DateFormat('dd MMM yyyy HH:mm');
    return AlertDialog(
      title: Text('Import ${widget.fileName}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<StatementSource>(
                key: const Key('statementSourceField'),
                initialValue: _source,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Statement from'),
                items: [
                  for (final s in StatementSource.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: (v) => setState(() => _source = v ?? _source),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  _column(
                    'Date',
                    _mapping.date,
                    (v) => _mapping.copyWith(date: v),
                    optional: false,
                  ),
                  _column(
                    'Time',
                    _mapping.time,
                    (v) => _mapping.copyWith(time: v),
                  ),
                  _column(
                    'Credit / deposit',
                    _mapping.credit,
                    (v) => _mapping.copyWith(credit: v),
                  ),
                  _column(
                    'Amount (if no credit column)',
                    _mapping.amount,
                    (v) => _mapping.copyWith(amount: v),
                  ),
                  _column(
                    'Reference (UTR / RRN)',
                    _mapping.reference,
                    (v) => _mapping.copyWith(reference: v),
                  ),
                  _column(
                    'Description',
                    _mapping.description,
                    (v) => _mapping.copyWith(description: v),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (parsed == null)
                Text(
                  'Choose the date column and a credit or amount column.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else ...[
                Text(
                  '${parsed.lines.length} credit(s) to import'
                  '${parsed.skipped > 0 ? ', ${parsed.skipped} debit or empty row(s) skipped' : ''}'
                  '${parsed.errors.isNotEmpty ? ', ${parsed.errors.length} unreadable' : ''}.',
                  key: const Key('statementPreviewCount'),
                ),
                for (final line in parsed.lines.take(5))
                  Text(
                    '${preview.format(line.at)}  '
                    '${(line.amountCents / 100).toStringAsFixed(2)}  '
                    '${line.reference ?? line.description ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                for (final error in parsed.errors.take(3))
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmImportButton'),
          onPressed: parsed == null || parsed.lines.isEmpty
              ? null
              : () => Navigator.pop(context, _ImportChoice(_mapping, _source)),
          child: const Text('Import'),
        ),
      ],
    );
  }
}

/// Pick the app payments one statement line pays for (several for a card
/// settlement batch).
class ManualMatchDialog extends StatefulWidget {
  const ManualMatchDialog({
    required this.line,
    required this.candidates,
    required this.money,
    super.key,
  });

  final SettlementLine line;
  final List<AppPayment> candidates;
  final String Function(int cents) money;

  @override
  State<ManualMatchDialog> createState() => _ManualMatchDialogState();
}

class _ManualMatchDialogState extends State<ManualMatchDialog> {
  final _chosen = <String>{};

  @override
  Widget build(BuildContext context) {
    final time = DateFormat('dd MMM, HH:mm');
    final total = widget.candidates
        .where((p) => _chosen.contains(p.id))
        .fold(0, (s, p) => s + p.amountCents);
    final difference = widget.line.amountCents - total;
    // Same amount first, then nearest in time.
    final sorted = [...widget.candidates]
      ..sort((a, b) {
        final byAmount = (a.amountCents - widget.line.amountCents)
            .abs()
            .compareTo((b.amountCents - widget.line.amountCents).abs());
        return byAmount != 0
            ? byAmount
            : a.at
                  .difference(widget.line.at)
                  .abs()
                  .compareTo(b.at.difference(widget.line.at).abs());
      });
    return AlertDialog(
      title: Text('Match ${widget.money(widget.line.amountCents)}'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [
                time.format(widget.line.at),
                ?widget.line.reference,
                ?widget.line.description,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            if (sorted.isEmpty)
              const Text('No open payments in the 4 days before this line.')
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final p in sorted)
                      CheckboxListTile(
                        dense: true,
                        value: _chosen.contains(p.id),
                        onChanged: (v) => setState(
                          () => v == true
                              ? _chosen.add(p.id)
                              : _chosen.remove(p.id),
                        ),
                        title: Text(
                          '${widget.money(p.amountCents)} · ${p.invoiceNumber}',
                        ),
                        subtitle: Text(
                          [
                            PaymentMethod.tryParse(p.method)?.label ?? p.method,
                            time.format(p.at),
                            ?p.reference,
                          ].join(' · '),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (_chosen.isNotEmpty)
              Text(
                difference == 0
                    ? 'Amounts match.'
                    : 'Difference ${widget.money(difference)} '
                          '(fees or a short payment).',
                key: const Key('matchDifference'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmMatchButton'),
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, _chosen.toList()),
          child: const Text('Match'),
        ),
      ],
    );
  }
}
