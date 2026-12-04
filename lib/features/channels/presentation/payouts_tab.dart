import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../reconciliation/data/statement_parser.dart';
import '../data/payout_service.dart';
import '../domain/sales_channel.dart';
import 'channel_providers.dart';

/// Payments: did Zomato, Swiggy and others pay what each order should have
/// brought after their commission, fees and tax deductions?
class PayoutsTab extends ConsumerStatefulWidget {
  const PayoutsTab({super.key});

  @override
  ConsumerState<PayoutsTab> createState() => _PayoutsTabState();
}

class _PayoutsTabState extends ConsumerState<PayoutsTab> {
  late DateTime _from;
  late DateTime _to; // exclusive
  bool _busy = false;
  bool _problemsOnly = false;

  static final _day = DateFormat('dd MMM yyyy');
  static final _time = DateFormat('dd MMM, HH:mm');

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _from = today.subtract(const Duration(days: 29));
    _to = today.add(const Duration(days: 1));
  }

  String _money(int cents) => CurrencyFormatter.formatCents(
    cents,
    currency: ref.read(currencyProvider),
  );

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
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
      _to = DateTime(picked.end.year, picked.end.month, picked.end.day + 1);
    });
  }

  Future<void> _import() async {
    if (_busy) return;
    final channels = await ref.read(salesChannelsProvider.future);
    if (!mounted || channels.isEmpty) return;
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Payout report', extensions: ['csv', 'xlsx']),
      ],
    );
    if (file == null) return;
    final rows = StatementParser.readRows(await file.readAsBytes(), file.name);
    if (rows.isEmpty) {
      _message('The file is empty.');
      return;
    }
    if (!mounted) return;
    final choice = await showDialog<(SalesChannel, PayoutMapping)>(
      context: context,
      builder: (_) => PayoutImportDialog(
        rows: rows,
        channels: channels,
        fileName: file.name,
      ),
    );
    if (choice == null) return;
    setState(() => _busy = true);
    try {
      final (channel, mapping) = choice;
      final parsed = PayoutService.parse(rows, mapping);
      final dataRows = rows.length - mapping.headerRow - 1;
      final result = await ref
          .read(payoutServiceProvider)
          .importPayouts(
            channel.id,
            parsed,
            skipped: dataRows - parsed.length,
            fileName: file.name,
          );
      ref.invalidate(payoutReportProvider);
      _message(
        'Imported ${result.added} payout(s) from ${channel.name}'
        '${result.duplicates > 0 ? ', ${result.duplicates} already there' : ''}'
        '${result.skipped > 0 ? ', ${result.skipped} row(s) skipped' : ''}.',
      );
    } catch (error) {
      _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(payoutReportProvider((from: _from, to: _to)));
    final report = async.value;
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _pickPeriod,
              icon: const Icon(Icons.date_range),
              label: Text(
                '${_day.format(_from)} – '
                '${_day.format(_to.subtract(const Duration(days: 1)))}',
              ),
            ),
            FilledButton.icon(
              key: const Key('importPayoutsButton'),
              onPressed: _busy ? null : _import,
              icon: const Icon(Icons.upload_file),
              label: const Text('Import payout report'),
            ),
            FilterChip(
              label: const Text('Problems only'),
              selected: _problemsOnly,
              onSelected: (v) => setState(() => _problemsOnly = v),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (report == null)
          async.hasError
              ? Text('${async.error}')
              : const LinearProgressIndicator()
        else ...[
          SectionCard(
            key: const Key('payoutSummary'),
            title: 'Online orders',
            description:
                'Expected payout = food value less the commission, fees, GST '
                'on them and TDS/TCS set for each app in Settings → '
                'Restaurant.',
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                _Figure('Orders', '${report.rows.length}'),
                _Figure('Food value', _money(report.billedCents)),
                _Figure('Deductions', _money(report.deductionsCents)),
                _Figure('Expected', _money(report.expectedCents)),
                _Figure('Received', _money(report.receivedCents)),
                _Figure(
                  'Not paid (overdue)',
                  _money(report.overdueCents),
                  error: report.overdueCents > 0,
                ),
                _Figure(
                  'Paid more / less',
                  _money(report.varianceCents),
                  error: report.varianceCents != 0,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Orders',
            child: report.rows.isEmpty
                ? const Text('No online orders were billed in this period.')
                : Column(
                    children: [
                      for (final row in report.rows)
                        if (!_problemsOnly ||
                            row.status == PayoutStatus.short ||
                            row.status == PayoutStatus.over ||
                            row.status == PayoutStatus.overdue)
                          ListTile(
                            key: ValueKey('payout-${row.saleId}'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${row.channelName} #${row.externalOrderId}',
                            ),
                            subtitle: Text(
                              '${row.invoiceNumber} · '
                              '${_time.format(row.orderedAt)} · food '
                              '${_money(row.billedCents)} · expected '
                              '${_money(row.expected.netCents)}',
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  row.paymentCount == 0
                                      ? '—'
                                      : _money(row.receivedCents),
                                ),
                                Text(
                                  row.status == PayoutStatus.short ||
                                          row.status == PayoutStatus.over
                                      ? '${row.status.label} '
                                            '${_money(row.differenceCents.abs())}'
                                      : row.status.label,
                                  style: TextStyle(
                                    color: switch (row.status) {
                                      PayoutStatus.paid => Colors.green,
                                      PayoutStatus.due => null,
                                      _ => theme.colorScheme.error,
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
          ),
          if (report.unmatched.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Payouts without a bill',
              description:
                  'The app paid for these order numbers, but no bill has '
                  'that order number. Check the order number on the bill.',
              child: Column(
                children: [
                  for (final p in report.unmatched)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${p.channelName} #${p.externalOrderId}'),
                      subtitle: p.paidOn == null
                          ? null
                          : Text(_day.format(p.paidOn!)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_money(p.netCents)),
                          IconButton(
                            tooltip: 'Delete',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await ref
                                  .read(payoutServiceProvider)
                                  .deletePayout(p.id);
                              ref.invalidate(payoutReportProvider);
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.error = false});

  final String label;
  final String value;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            color: error ? theme.colorScheme.error : null,
          ),
        ),
      ],
    );
  }
}

/// Which app the payout report is from, and which columns hold the order
/// number and the amount paid.
class PayoutImportDialog extends StatefulWidget {
  const PayoutImportDialog({
    required this.rows,
    required this.channels,
    required this.fileName,
    super.key,
  });

  final List<List<String>> rows;
  final List<SalesChannel> channels;
  final String fileName;

  @override
  State<PayoutImportDialog> createState() => _PayoutImportDialogState();
}

class _PayoutImportDialogState extends State<PayoutImportDialog> {
  late SalesChannel _channel;
  late PayoutMapping _mapping;

  @override
  void initState() {
    super.initState();
    final lower = widget.fileName.toLowerCase();
    _channel = widget.channels.firstWhere(
      (c) => lower.contains(c.name.toLowerCase()),
      orElse: () => widget.channels.first,
    );
    _mapping = PayoutMapping.guess(widget.rows);
  }

  List<String> get _header => widget.rows.isEmpty
      ? const []
      : widget.rows[_mapping.headerRow.clamp(0, widget.rows.length - 1)];

  Widget _column(String label, int value, void Function(int) set) {
    return DropdownButtonFormField<int>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: -1, child: Text('(none)')),
        for (final (i, name) in _header.indexed)
          DropdownMenuItem(
            value: i,
            child: Text(
              name.isEmpty ? 'Column ${i + 1}' : name,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) => setState(() => set(v ?? -1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = PayoutService.parse(widget.rows, _mapping);
    return AlertDialog(
      title: const Text('Import payout report'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<SalesChannel>(
                key: const Key('payoutChannelField'),
                initialValue: _channel,
                decoration: const InputDecoration(labelText: 'From'),
                items: [
                  for (final c in widget.channels)
                    DropdownMenuItem(value: c, child: Text(c.name)),
                ],
                onChanged: (c) => setState(() => _channel = c ?? _channel),
              ),
              const SizedBox(height: 8),
              _column(
                'Order number',
                _mapping.orderId,
                (v) => _mapping = _mapping.copyWith(orderId: v),
              ),
              _column(
                'Amount paid for the order',
                _mapping.net,
                (v) => _mapping = _mapping.copyWith(net: v),
              ),
              _column(
                'Payout date (optional)',
                _mapping.date,
                (v) => _mapping = _mapping.copyWith(date: v),
              ),
              _column(
                'UTR / reference (optional)',
                _mapping.reference,
                (v) => _mapping = _mapping.copyWith(reference: v),
              ),
              const SizedBox(height: 12),
              Text(
                _mapping.isComplete
                    ? '${preview.length} order(s) found.'
                    : 'Choose the order number and amount columns.',
              ),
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
          key: const Key('confirmPayoutImportButton'),
          onPressed: _mapping.isComplete && preview.isNotEmpty
              ? () => Navigator.pop(context, (_channel, _mapping))
              : null,
          child: const Text('Import'),
        ),
      ],
    );
  }
}
