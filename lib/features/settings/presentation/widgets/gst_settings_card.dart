import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/section_card.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/tax/gst.dart';

/// Products that need attention before GST billing: a rate that is not a
/// GST slab, or no HSN/SAC code.
final gstProductCheckProvider =
    FutureProvider.autoDispose<({int offSlab, int noHsn})>((ref) async {
      final db = await ref.watch(appDatabaseProvider).database;
      final slabs = gstRateChoicesBp.join(',');
      final rows = await db.rawQuery('''
        SELECT
          SUM(CASE WHEN gst_rate_bp NOT IN ($slabs) THEN 1 ELSE 0 END)
            AS off_slab,
          SUM(CASE WHEN hsn_sac IS NULL OR TRIM(hsn_sac) = '' THEN 1 ELSE 0 END)
            AS no_hsn
        FROM products WHERE is_active = 1
      ''');
      final row = rows.first;
      return (
        offSlab: (row['off_slab'] as num?)?.toInt() ?? 0,
        noHsn: (row['no_hsn'] as num?)?.toInt() ?? 0,
      );
    });

/// Settings → Tax: Indian GST billing.
class GstSettingsCard extends ConsumerStatefulWidget {
  const GstSettingsCard({super.key});

  @override
  ConsumerState<GstSettingsCard> createState() => _GstSettingsCardState();
}

class _GstSettingsCardState extends ConsumerState<GstSettingsCard> {
  final _formKey = GlobalKey<FormState>();
  late GstSettings _draft;
  late final TextEditingController _gstin;
  late final TextEditingController _legalName;
  late final TextEditingController _prefix;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _draft = ref.read(appSettingsProvider).gst;
    _gstin = TextEditingController(text: _draft.gstin);
    _legalName = TextEditingController(text: _draft.legalName);
    _prefix = TextEditingController(text: _draft.invoicePrefix);
  }

  @override
  void dispose() {
    _gstin.dispose();
    _legalName.dispose();
    _prefix.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final gstin = _gstin.text.trim().toUpperCase();
    final next = _draft.copyWith(
      gstin: gstin,
      legalName: _legalName.text.trim(),
      invoicePrefix: InvoicePrefix.clean(_prefix.text),
      stateCode: Gstin.isValid(gstin) ? gstin.substring(0, 2) : null,
    );
    setState(() => _saving = true);
    try {
      await ref
          .read(appSettingsProvider.notifier)
          .update((s) => s.copyWith(gst: next));
      _draft = next;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('GST settings saved.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final check = ref.watch(gstProductCheckProvider).value;
    final gstinValid = Gstin.isValid(_gstin.text);
    final sample = GstFinancialYear.invoicePrefix(
      InvoicePrefix.clean(_prefix.text),
      DateTime.now(),
    );

    return SectionCard(
      title: 'GST billing (India)',
      description:
          'Bills become GST tax invoices: each product is taxed at its own '
          'GST rate, split into CGST and SGST (IGST for a business buyer '
          'from another state), with HSN/SAC codes, a tax summary and a new '
          'invoice series for each financial year. When off, the single tax '
          'percentage below is used.',
      trailing: Switch(
        value: _draft.enabled,
        onChanged: (value) =>
            setState(() => _draft = _draft.copyWith(enabled: value)),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: TextFormField(
                    controller: _gstin,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 15,
                    decoration: InputDecoration(
                      labelText: 'Shop GSTIN',
                      helperText: gstinValid
                          ? gstStates[_gstin.text.substring(0, 2)]
                          : null,
                      counterText: '',
                    ),
                    validator: (value) => Gstin.problem(value),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: TextFormField(
                    controller: _legalName,
                    decoration: const InputDecoration(
                      labelText: 'Legal name (as registered)',
                    ),
                  ),
                ),
                if (!gstinValid)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: DropdownButtonFormField<String>(
                      initialValue: gstStates.containsKey(_draft.stateCode)
                          ? _draft.stateCode
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Shop state',
                      ),
                      items: [
                        for (final entry in gstStates.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              '${entry.key} ${entry.value}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(
                        () => _draft = _draft.copyWith(stateCode: value),
                      ),
                    ),
                  ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: DropdownButtonFormField<GstRegistration>(
                    initialValue: _draft.registration,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Registration',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: GstRegistration.regular,
                        child: Text('Regular (tax invoice)'),
                      ),
                      DropdownMenuItem(
                        value: GstRegistration.composition,
                        child: Text(
                          'Composition (bill of supply)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (value) => setState(
                      () => _draft = _draft.copyWith(registration: value),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: TextFormField(
                    controller: _prefix,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: InvoicePrefix.maxLength,
                    decoration: InputDecoration(
                      labelText: 'Invoice prefix (optional)',
                      helperText: 'Next invoice like ${sample}0001',
                      counterText: '',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue:
                        gstRateChoicesBp.contains(_draft.defaultRateBp)
                        ? _draft.defaultRateBp
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'GST rate for new products',
                    ),
                    items: [
                      for (final bp in gstRateChoicesBp)
                        DropdownMenuItem(
                          value: bp,
                          child: Text(formatRateBp(bp)),
                        ),
                    ],
                    onChanged: (value) => setState(
                      () => _draft = _draft.copyWith(defaultRateBp: value),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('New products: price includes GST'),
              subtitle: const Text(
                'Usual for restaurants and retail counters (MRP).',
              ),
              value: _draft.pricesIncludeTax,
              onChanged: (value) => setState(
                () => _draft = _draft.copyWith(pricesIncludeTax: value),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Round bill total to the nearest rupee'),
              value: _draft.roundOff,
              onChanged: (value) =>
                  setState(() => _draft = _draft.copyWith(roundOff: value)),
            ),
            if (_draft.enabled &&
                check != null &&
                (check.offSlab > 0 || check.noHsn > 0)) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  [
                    if (check.offSlab > 0)
                      '${check.offSlab} product(s) have a tax rate that is '
                          'not a GST rate.',
                    if (check.noHsn > 0)
                      '${check.noHsn} product(s) have no HSN/SAC code.',
                    'Review them in Products before billing.',
                  ].join(' '),
                  style: TextStyle(
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save GST settings'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
