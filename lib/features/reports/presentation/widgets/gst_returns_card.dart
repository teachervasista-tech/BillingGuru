import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/widgets/section_card.dart';
import '../../../../core/currency/currency_formatter.dart';
import '../../../../core/currency/currency_provider.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/storage/save_file.dart';
import '../../data/services/gstr1_service.dart';

final gstr1ServiceProvider = Provider<Gstr1Service>(
  (ref) => Gstr1Service(database: ref.watch(appDatabaseProvider)),
);

final gstr1ReportProvider = FutureProvider.autoDispose
    .family<Gstr1Report, DateTime>(
      (ref, month) => ref.watch(gstr1ServiceProvider).build(month),
    );

/// Reports: GST summary for a month and the GSTR-1 export (shown when GST
/// billing is on).
class GstReturnsCard extends ConsumerStatefulWidget {
  const GstReturnsCard({super.key});

  @override
  ConsumerState<GstReturnsCard> createState() => _GstReturnsCardState();
}

class _GstReturnsCardState extends ConsumerState<GstReturnsCard> {
  late DateTime _month;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    // Returns are usually filed for the month just ended.
    _month = now.day <= 11
        ? DateTime(now.year, now.month - 1)
        : DateTime(now.year, now.month);
  }

  Future<void> _export(Gstr1Report report) async {
    final gstin = ref.read(appSettingsProvider).gst.gstin;
    final name =
        'GSTR1_${gstin.isEmpty ? 'shop' : gstin}_'
        '${DateFormat('MMyyyy').format(report.month)}.zip';
    setState(() => _exporting = true);
    try {
      final message = await saveOrShareFile(
        suggestedName: name,
        typeGroup: const XTypeGroup(label: 'ZIP', extensions: ['zip']),
        mimeType: 'application/zip',
        bytes: () async => report.toZip(),
      );
      if (message != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gst = ref.watch(appSettingsProvider).gst;
    final currency = ref.watch(currencyProvider);
    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);
    final reportAsync = ref.watch(gstr1ReportProvider(_month));
    final report = reportAsync.value;

    return SectionCard(
      title: 'GST returns',
      description: gst.isComposition
          ? 'Composition scheme: quarterly CMP-08 is filed instead of GSTR-1. '
                'Bills of supply are not included here.'
          : 'Outward supplies for GSTR-1. Export creates the CSV files the '
                'GST offline tool imports (B2B, B2CS, credit notes, HSN '
                'summary, documents issued).',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month - 1),
            ),
          ),
          Text(DateFormat('MMM yyyy').format(_month)),
          IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month + 1),
            ),
          ),
        ],
      ),
      child: report == null
          ? (reportAsync.hasError
                ? Text('Could not build the report: ${reportAsync.error}')
                : const LinearProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    _Figure('Invoices', '${report.totals.invoices}'),
                    _Figure('Cancelled', '${report.totals.cancelled}'),
                    _Figure('Credit notes', '${report.totals.creditNotes}'),
                    _Figure('Taxable value', money(report.totals.taxableCents)),
                    _Figure('CGST', money(report.totals.cgstCents)),
                    _Figure('SGST', money(report.totals.sgstCents)),
                    _Figure('IGST', money(report.totals.igstCents)),
                    if (report.totals.cessCents != 0)
                      _Figure('Cess', money(report.totals.cessCents)),
                    if (report.totals.ecoTaxableCents != 0)
                      _Figure(
                        'Via apps, GST paid by app',
                        money(report.totals.ecoTaxableCents),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _exporting || gst.isComposition
                        ? null
                        : () => _export(report),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Export GSTR-1'),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(value, style: theme.textTheme.titleMedium),
      ],
    );
  }
}
