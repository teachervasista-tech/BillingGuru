import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/config/app_platform.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/currency/money_input.dart';
import '../../../core/printing/receipt_paper_size.dart';
import '../../../core/printing/receipt_printer_dialog.dart';
import '../../../core/settings/app_settings_provider.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../checkout/domain/payment.dart';
import '../data/day_close_service.dart';
import 'payments_providers.dart';

class DayCloseTab extends ConsumerStatefulWidget {
  const DayCloseTab({super.key});

  @override
  ConsumerState<DayCloseTab> createState() => _DayCloseTabState();
}

class _DayCloseTabState extends ConsumerState<DayCloseTab> {
  final _opening = TextEditingController();
  final _counted = TextEditingController();
  final _notes = TextEditingController();
  bool _allDevices = false;
  bool _closing = false;

  @override
  void dispose() {
    _opening.dispose();
    _counted.dispose();
    _notes.dispose();
    super.dispose();
  }

  String _money(int cents) => CurrencyFormatter.formatCents(
    cents,
    currency: ref.read(currencyProvider),
  );

  Future<void> _printShift(ShiftRecord shift) async {
    final paper = ref.read(receiptPaperSizeProvider);
    final text = formatZReport(
      shift,
      businessName: ref.read(appSettingsProvider).business.displayName,
      amount: MoneyInput.format,
      width: paper.columns,
    );
    await showTextPrintDialog(
      context,
      title: 'Print day close',
      text: text,
      paperSize: paper,
    );
  }

  Future<void> _close(DayCloseSummary summary) async {
    final opening = MoneyInput.parse(_opening.text) ?? 0;
    final counted = MoneyInput.parse(_counted.text);
    if (counted == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Count the cash in the drawer first.')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Close the day?'),
        content: Text(
          'Sales after this start a new session. Counted '
          '${_money(counted)}, expected '
          '${_money(summary.expectedCash(opening))}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Close day'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _closing = true);
    try {
      final shift = await ref
          .read(dayCloseServiceProvider)
          .close(
            summary: summary,
            openingCashCents: opening,
            countedCashCents: counted,
            userId: ref.read(currentUserProvider)?.id,
            notes: _notes.text,
          );
      _counted.clear();
      _notes.clear();
      ref.invalidate(dayCloseSummaryProvider);
      ref.invalidate(shiftHistoryProvider);
      if (mounted) await _printShift(shift);
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summaryAsync = ref.watch(dayCloseSummaryProvider(_allDevices));
    final history = ref.watch(shiftHistoryProvider).value ?? const [];
    final summary = summaryAsync.value;
    final time = DateFormat('dd MMM, HH:mm');
    final opening = MoneyInput.parse(_opening.text) ?? 0;
    final counted = MoneyInput.parse(_counted.text);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(dayCloseSummaryProvider);
        ref.invalidate(shiftHistoryProvider);
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: 'This session',
            description: summary == null
                ? null
                : 'Since ${time.format(summary.from)} · ${summary.bills} '
                      'bill(s)${summary.voided > 0 ? ', ${summary.voided} voided' : ''}',
            trailing: IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: () => ref.invalidate(dayCloseSummaryProvider),
            ),
            child: summary == null
                ? (summaryAsync.hasError
                      ? Text('${summaryAsync.error}')
                      : const LinearProgressIndicator())
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (AppPlatform.isDesktop)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Include paired phones'),
                          subtitle: const Text(
                            'View only. Each phone closes its own cash.',
                          ),
                          value: _allDevices,
                          onChanged: (v) => setState(() => _allDevices = v),
                        ),
                      for (final method in PaymentMethod.values)
                        if (summary.byMethod[method.name] case final m?
                            when m.receivedCents != 0 || m.refundedCents != 0)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${method.label} · ${m.bills} bill(s)'),
                            subtitle: m.refundedCents == 0
                                ? null
                                : Text('Refunds -${_money(m.refundedCents)}'),
                            trailing: Text(
                              _money(m.netCents),
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                      const Divider(),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Total'),
                        trailing: Text(
                          _money(summary.netCents),
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          if (summary != null && !_allDevices)
            SectionCard(
              title: 'Count the cash',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: TextField(
                          key: const Key('openingCashField'),
                          controller: _opening,
                          inputFormatters: MoneyInput.formatters,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Opening cash (float)',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: TextField(
                          key: const Key('countedCashField'),
                          controller: _counted,
                          inputFormatters: MoneyInput.formatters,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Cash counted in the drawer',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Expected cash: ${_money(summary.expectedCash(opening))}',
                    style: theme.textTheme.titleSmall,
                  ),
                  if (counted != null)
                    Text(
                      switch (counted - summary.expectedCash(opening)) {
                        0 => 'The drawer matches.',
                        > 0 && final over => 'Over by ${_money(over)}',
                        final short => 'Short by ${_money(-short)}',
                      },
                      key: const Key('cashVariance'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: counted == summary.expectedCash(opening)
                            ? null
                            : theme.colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notes,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      key: const Key('closeDayButton'),
                      onPressed: _closing ? null : () => _close(summary),
                      icon: const Icon(Icons.lock_clock),
                      label: const Text('Close day and print'),
                    ),
                  ),
                ],
              ),
            ),
          if (history.isNotEmpty) ...[
            const SizedBox(height: 16),
            SectionCard(
              title: 'Past day closes',
              child: Column(
                children: [
                  for (final shift in history.take(30))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${time.format(shift.openedAt)} – '
                        '${time.format(shift.closedAt)}',
                      ),
                      subtitle: Text(
                        [
                          ?shift.deviceId,
                          ?shift.userName,
                          shift.varianceCents == 0
                              ? 'Cash matched'
                              : shift.varianceCents > 0
                              ? 'Over ${_money(shift.varianceCents)}'
                              : 'Short ${_money(-shift.varianceCents)}',
                        ].join(' · '),
                      ),
                      trailing: IconButton(
                        tooltip: 'Print',
                        icon: const Icon(Icons.print_outlined),
                        onPressed: () => _printShift(shift),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
