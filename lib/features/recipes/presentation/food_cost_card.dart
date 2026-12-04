import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/widgets/section_card.dart';
import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/period/date_range.dart';
import '../../../core/settings/app_settings_provider.dart';
import 'recipe_providers.dart';

/// Reports: food cost for the period: what the recipes say was used, what
/// was wasted or missing at stock counts, against food sales; the dishes
/// with their food cost %; ingredients that will run out soon.
class FoodCostCard extends ConsumerWidget {
  const FoodCostCard({
    required this.preset,
    required this.periodLabel,
    this.compact = false,
    super.key,
  });

  final PeriodPreset preset;
  final String periodLabel;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = preset.rangeFor(
      DateTime.now(),
      financialYearStartMonth: ref.watch(
        appSettingsProvider.select((s) => s.financialYearStartMonth),
      ),
    )!;
    final async = ref.watch(
      foodCostReportProvider((from: range.from, to: range.to)),
    );
    final currency = ref.watch(currencyProvider);
    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);
    final theme = Theme.of(context);
    final report = async.value;

    return SectionCard(
      key: const Key('foodCostCard'),
      title: 'Food cost',
      description:
          'Ingredients used by dishes with a recipe, $periodLabel, at '
          "today's cost prices.",
      child: report == null
          ? (async.hasError
                ? Text('${async.error}')
                : const LinearProgressIndicator())
          : report.dishes.isEmpty && report.ingredients.isEmpty
          ? const Text(
              'No dishes with a recipe were sold. Add recipes to dishes in '
              'Products.',
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 24,
                  runSpacing: 8,
                  children: [
                    _Figure('Food sales', money(report.foodSalesCents)),
                    _Figure(
                      'By recipe',
                      '${money(report.theoreticalCents)} · '
                          '${report.percentOf(report.theoreticalCents).toStringAsFixed(1)}%',
                    ),
                    _Figure('Wasted', money(report.wastageCents)),
                    _Figure(
                      'Missing at counts',
                      money(report.countedLossCents),
                    ),
                    _Figure(
                      'Actual food cost',
                      '${money(report.actualCents)} · '
                          '${report.percentOf(report.actualCents).toStringAsFixed(1)}%',
                      key: const Key('actualFoodCost'),
                      emphasis: true,
                    ),
                  ],
                ),
                if (report.dishes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Dishes', style: theme.textTheme.titleSmall),
                  for (final dish in report.dishes.take(compact ? 5 : 15))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(dish.name),
                      subtitle: Text(
                        '${dish.sold} sold · ${money(dish.salesCents)} · '
                        'cost ${money(dish.unitCostCents)} each',
                      ),
                      trailing: Text(
                        '${dish.foodCostPercent.toStringAsFixed(1)}%',
                        style: TextStyle(
                          color: dish.foodCostPercent > 40
                              ? theme.colorScheme.error
                              : null,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
                if (report.ingredients.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Biggest ingredient costs',
                    style: theme.textTheme.titleSmall,
                  ),
                  for (final ing in report.ingredients.take(compact ? 5 : 10))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(ing.name),
                      subtitle: Text(
                        [
                          'used ${ing.unit.format(ing.usedQuantity)}',
                          if (ing.wastedQuantity != 0)
                            'wasted ${ing.unit.format(ing.wastedQuantity)}',
                          if (ing.countedLoss != 0)
                            'missing ${ing.unit.format(ing.countedLoss)}',
                        ].join(' · '),
                      ),
                      trailing: Text(money(ing.totalCents)),
                    ),
                ],
                if (report.reorder.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Buy soon',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  for (final r in report.reorder)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.shopping_cart_outlined),
                      title: Text(r.name),
                      subtitle: Text(
                        '${r.unit.format(r.stock)} left · about '
                        '${r.daysLeft.isFinite ? r.daysLeft.toStringAsFixed(1) : '-'} '
                        'day(s) at ${r.unit.format(r.dailyUse.round())} a day',
                      ),
                      trailing: Text(
                        'Buy ${r.unit.format(r.suggestedQuantity)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.emphasis = false, super.key});

  final String label;
  final String value;
  final bool emphasis;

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
          style: emphasis
              ? theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                )
              : theme.textTheme.titleSmall,
        ),
      ],
    );
  }
}
