import 'package:billing_guru/core/currency/currency_provider.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/settings/app_settings_provider.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../expenses/presentation/widgets/category_spend_card.dart';
import '../providers/report_providers.dart';
import 'profit_loss_card.dart';
import 'daily_sales_card.dart';
import 'gst_returns_card.dart';
import '../../../recipes/presentation/food_cost_card.dart';
import 'low_stock_card.dart';
import 'payment_methods_card.dart';
import 'top_products_card.dart';

class ReportsDashboardSection extends ConsumerStatefulWidget {
  const ReportsDashboardSection({
    this.showTitle = true,
    this.showFilter = true,
    this.compact = false,
    super.key,
  });

  final bool showTitle;
  final bool showFilter;
  final bool compact;

  @override
  ConsumerState<ReportsDashboardSection> createState() {
    return _ReportsDashboardSectionState();
  }
}

class _ReportsDashboardSectionState
    extends ConsumerState<ReportsDashboardSection> {
  ReportPeriodType _periodType = ReportPeriodType.last7Days;

  /// The last report shown. While another period loads it stays on screen,
  /// so the list (and its scroll position) is not swapped for a spinner.
  ReportData? _lastReport;

  @override
  Widget build(BuildContext context) {
    final selectedCurrency = ref.watch(currencyProvider);
    final canSeeProfit = ref.watch(canProvider(Permission.viewReports));
    final expensesEnabled =
        ref.watch(appFeaturesProvider).expensesEnabled && canSeeProfit;

    final filter = ReportFilter(type: _periodType);

    final reportAsync = ref.watch(reportProvider(filter));
    if (reportAsync.hasError && !reportAsync.isLoading) {
      return _ReportErrorCard(
        error: reportAsync.error!,
        onRetry: () async {
          final _ = await ref.refresh(reportProvider(filter).future);
        },
      );
    }
    final loaded = reportAsync.value;
    if (loaded != null) _lastReport = loaded;
    final report = loaded ?? _lastReport;
    if (report == null) {
      return const SizedBox(
        height: 280,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final reloading = loaded == null;

    return Builder(
      builder: (context) {
        final compactPadding = MediaQuery.sizeOf(context).width < 600;
        return ListView(
          key: const PageStorageKey<String>('dashboard-reports'),
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.all(compactPadding ? 12 : 24),
          children: [
            if (widget.showTitle) ...[
              Text(
                'Business overview',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Sales, products, payments, and stock overview.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
            ],
            if (widget.showFilter) ...[
              _ReportFilterSegmentedButton(
                selectedType: _periodType,
                onTypeChanged: (type) {
                  setState(() {
                    _periodType = type;
                  });
                },
              ),
              // The same height either way, so nothing below moves.
              SizedBox(
                height: 24,
                child: reloading
                    ? const Align(
                        key: Key('reportReloading'),
                        alignment: Alignment.center,
                        child: LinearProgressIndicator(minHeight: 2),
                      )
                    : null,
              ),
            ],

            if (canSeeProfit)
              ProfitLossCard(
                profitLoss: report.profitLoss,
                currency: selectedCurrency,
                periodLabel: _periodType.label,
                expenseSpend: report.expenseSpend,
              ),
            if (expensesEnabled) ...[
              const SizedBox(height: 24),
              CategorySpendCard(
                title: 'Expenses vs budget',
                spend: report.expenseSpend,
              ),
            ],
            const SizedBox(height: 24),
            DailySalesCard(
              reports: report.dailySales,
              currency: selectedCurrency,
            ),
            if (canSeeProfit &&
                !widget.compact &&
                ref.watch(appSettingsProvider).gst.enabled) ...[
              const SizedBox(height: 24),
              const GstReturnsCard(),
            ],
            if (canSeeProfit &&
                !widget.compact &&
                ref.watch(appFeaturesProvider).restaurantEnabled) ...[
              const SizedBox(height: 24),
              FoodCostCard(
                preset: _periodType.preset,
                periodLabel: _periodType.phrase,
              ),
            ],
            const SizedBox(height: 24),
            PaymentMethodsCard(
              reports: report.paymentMethods,
              currency: selectedCurrency,
            ),
            const SizedBox(height: 24),
            TopProductsCard(
              reports: report.topProducts,
              currency: selectedCurrency,
              limit: widget.compact ? 5 : 10,
            ),
            const SizedBox(height: 24),
            LowStockCard(
              products: report.lowStockProducts,
              periodLabel: _selectedPeriodLabel,
              currency: selectedCurrency,
              limit: widget.compact ? 5 : 20,
            ),
          ],
        );
      },
    );
  }

  String get _selectedPeriodLabel => _periodType.phrase;
}

class _ReportFilterSegmentedButton extends StatelessWidget {
  const _ReportFilterSegmentedButton({
    required this.selectedType,
    required this.onTypeChanged,
  });

  final ReportPeriodType selectedType;
  final ValueChanged<ReportPeriodType> onTypeChanged;

  @override
  Widget build(BuildContext context) {
    // Fills the width when there is room; scrolls sideways when the periods
    // don't fit (phones, large text). Labels stay on one line: no check mark
    // on the selected period (its fill shows it), and no wrapping.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        key: const Key('reportPeriodSelector'),
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: SegmentedButton<ReportPeriodType>(
            showSelectedIcon: false,
            segments: [
              for (final type in ReportPeriodType.values)
                ButtonSegment(
                  value: type,
                  label: Text(
                    type.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
            ],
            selected: {selectedType},
            onSelectionChanged: (selected) {
              if (selected.isEmpty) {
                return;
              }

              onTypeChanged(selected.first);
            },
          ),
        ),
      ),
    );
  }
}

class _ReportErrorCard extends StatelessWidget {
  const _ReportErrorCard({required this.error, required this.onRetry});

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              color: Theme.of(context).colorScheme.error,
              size: 64,
            ),
            const SizedBox(height: 12),
            Text(
              'Unable to load dashboard reports.',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              error.toString(),
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                onRetry();
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
