import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/widgets/responsive.dart';
import '../../../../app/widgets/period_dropdown.dart';
import '../../../../core/currency/currency_formatter.dart';
import '../../../../core/currency/currency_provider.dart';
import '../../../../core/export/csv_export.dart';
import '../../../../core/period/date_range.dart';
import '../../../../core/storage/open_file.dart';
import '../../domain/expense.dart';
import '../expense_providers.dart';
import '../widgets/category_spend_card.dart';
import '../widgets/expense_form_dialog.dart';
import '../widgets/recurring_expenses_dialog.dart';
import '../../../../app/widgets/search_box.dart';
import '../../../../app/widgets/summary_tile.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _export(ExpensesState state) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await CsvExport.save(
      suggestedName:
          'expenses-${DateFormat('yyyyMMdd').format(DateTime.now())}.csv',
      rows: [
        [
          'Date',
          'Category',
          'Amount',
          'Tax',
          'Paid by',
          'Vendor',
          'Reference',
          'Note',
        ],
        for (final e in state.expenses)
          [
            DateFormat('yyyy-MM-dd').format(e.expenseDate),
            state.categoryById(e.categoryId)?.name ?? '',
            CsvExport.amount(e.amountCents),
            CsvExport.amount(e.taxCents),
            e.paymentMethod.label,
            e.vendor,
            e.referenceNo,
            e.note,
          ],
        const <Object?>[],
        for (final entry in _totalsByCategory(state).entries)
          ['${entry.key} total', '', CsvExport.amount(entry.value)],
        ['Total', '', CsvExport.amount(state.totalCents)],
      ],
    );
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncState = ref.watch(expensesViewModelProvider);
    final viewModel = ref.read(expensesViewModelProvider.notifier);
    final currency = ref.watch(currencyProvider);
    final compact = Breakpoints.isCompact(context);

    ref.listen(expensesViewModelProvider, (previous, next) {
      final created = next.value?.recurringCreated ?? 0;
      if (created > 0 && previous?.value?.recurringCreated != created) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$created recurring expense${created == 1 ? '' : 's'} added.',
            ),
          ),
        );
      }
    });

    final period = PeriodDropdown(
      selected: asyncState.value?.period ?? PeriodPreset.month,
      onChanged: viewModel.setPeriod,
    );
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final searchField = TextField(
      controller: _search,
      decoration: InputDecoration(
        labelText: 'Search expenses',
        hintText: 'Vendor, note or reference',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          tooltip: 'Clear search',
          icon: const Icon(Icons.clear),
          onPressed: () {
            _search.clear();
            viewModel.search('');
          },
        ),
      ),
      onChanged: viewModel.search,
    );
    final addButton = FilledButton.icon(
      key: const Key('addExpenseButton'),
      onPressed: () => showExpenseFormDialog(context),
      icon: const Icon(Icons.add),
      label: Text(compact ? 'Add' : 'Add expense'),
    );

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Expenses'),
        actions: [
          IconButton(
            tooltip: 'Recurring expenses',
            icon: const Icon(Icons.repeat),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const RecurringExpensesDialog(),
            ),
          ),
          IconButton(
            tooltip: 'Export to CSV',
            icon: const Icon(Icons.download_outlined),
            onPressed: asyncState.value == null
                ? null
                : () => _export(asyncState.value!),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: viewModel.refresh,
          ),
        ],
      ),
      body: ScrollWhenShort(
        child: Padding(
          padding: Breakpoints.pagePadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Search and Add on one row; the period selector joins them on
              // wide screens and sits below on phones. With large text the
              // search box gets a row of its own.
              if (largeText) ...[
                SearchBox(child: searchField),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [period, addButton],
                ),
              ] else ...[
                Row(
                  children: [
                    SearchBox.inRow(searchField),
                    if (!compact) ...[const SizedBox(width: 8), period],
                    const SizedBox(width: 8),
                    addButton,
                  ],
                ),
                if (compact) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: period,
                  ),
                ],
              ],
              if (asyncState.value case final state?) ...[
                const SizedBox(height: 8),
                _MonthCategoryTotals(
                  state: state,
                  onCategoryTap: (id) =>
                      viewModel.setCategory(state.categoryId == id ? null : id),
                ),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: asyncState.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Unable to load expenses:\n$error'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () =>
                              ref.invalidate(expensesViewModelProvider),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                  data: (state) {
                    final total = _TotalCard(
                      label: state.categoryId == null
                          ? 'Total spent'
                          : 'Spent on '
                                '${state.categoryById(state.categoryId!)?.name ?? ''}',
                      amount: CurrencyFormatter.formatCents(
                        state.totalCents,
                        currency: currency,
                      ),
                      count: state.expenses.length,
                      overBudget: state.overBudgetCount,
                    );
                    final spend = CategorySpendCard(
                      spend: state.spend,
                      selectedCategoryId: state.categoryId,
                      onCategoryTap: (id) => viewModel.setCategory(
                        state.categoryId == id ? null : id,
                      ),
                    );
                    // Phones: total on top, spend by category in a sheet.
                    if (compact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          total,
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                showDragHandle: true,
                                builder: (_) => Consumer(
                                  builder: (context, ref, _) {
                                    final s = ref
                                        .watch(expensesViewModelProvider)
                                        .value;
                                    return ListView(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.all(12),
                                      children: [
                                        if (s != null)
                                          CategorySpendCard(
                                            spend: s.spend,
                                            selectedCategoryId: s.categoryId,
                                            onCategoryTap: (id) {
                                              viewModel.setCategory(
                                                s.categoryId == id ? null : id,
                                              );
                                              Navigator.pop(context);
                                            },
                                          ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                              icon: const Icon(Icons.pie_chart_outline),
                              label: const Text('Spend by category'),
                            ),
                          ),
                          Expanded(child: _ExpenseList(state: state)),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: _ExpenseList(state: state)),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 340,
                          child: ListView(
                            children: [total, const SizedBox(height: 8), spend],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The listed expenses' amounts per category name, highest first.
Map<String, int> _totalsByCategory(ExpensesState state) {
  final totals = <String, int>{};
  for (final e in state.expenses) {
    final name = state.categoryById(e.categoryId)?.name ?? 'Unknown';
    totals[name] = (totals[name] ?? 0) + e.amountCents;
  }
  final sorted = totals.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return Map.fromEntries(sorted);
}

/// This month's spending: the total, then one tile per category (tap to
/// show only that category). Always the current month, whatever period the
/// list below shows.
class _MonthCategoryTotals extends ConsumerWidget {
  const _MonthCategoryTotals({
    required this.state,
    required this.onCategoryTap,
  });

  final ExpensesState state;
  final ValueChanged<String> onCategoryTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyProvider);
    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);

    return Wrap(
      key: const Key('expenseMonthTotals'),
      spacing: 8,
      runSpacing: 6,
      children: [
        SummaryTile(
          key: const Key('expenseMonthTotal'),
          label: 'This month',
          value: money(state.monthTotalCents),
          icon: Icons.calendar_month_outlined,
          emphasis: true,
        ),
        for (final spend in state.monthSpend)
          SummaryTile(
            key: Key('expenseMonthTotal-${spend.category.id}'),
            label: spend.category.name,
            value: money(spend.spentCents),
            icon: spend.isOverBudget ? Icons.warning_amber : Icons.circle,
            iconColor: spend.isOverBudget
                ? Theme.of(context).colorScheme.error
                : Color(spend.category.color),
            selected: state.categoryId == spend.category.id,
            onTap: () => onCategoryTap(spend.category.id),
          ),
      ],
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({
    required this.label,
    required this.amount,
    required this.count,
    required this.overBudget,
  });

  final String label;
  final String amount;
  final int count;
  final int overBudget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              amount,
              key: const Key('expensesTotal'),
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(
              '$count expense${count == 1 ? '' : 's'}',
              style: theme.textTheme.bodySmall,
            ),
            if (overBudget > 0) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    Icons.warning_amber,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '$overBudget categor${overBudget == 1 ? 'y' : 'ies'} '
                    'over budget',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExpenseList extends ConsumerWidget {
  const _ExpenseList({required this.state});

  final ExpensesState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.expenses.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 12),
            const Text('No expenses for this period.'),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: state.expenses.length,
      itemBuilder: (context, index) {
        final expense = state.expenses[index];
        return ExpenseTile(
          expense: expense,
          category: state.categoryById(expense.categoryId),
        );
      },
    );
  }
}

class ExpenseTile extends ConsumerWidget {
  const ExpenseTile({required this.expense, this.category, super.key});

  final Expense expense;
  final ExpenseCategory? category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(currencyProvider);
    final color = Color(category?.color ?? 0xFF9E9E9E);
    final details = [
      DateFormat.yMMMd().format(expense.expenseDate),
      category?.name ?? 'Unknown',
      expense.paymentMethod.label,
      if (expense.referenceNo != null) '#${expense.referenceNo}',
    ].join(' · ');

    return Card(
      margin: const EdgeInsets.only(bottom: 4),
      child: ListTile(
        onTap: () => showExpenseFormDialog(context, expense: expense),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.18),
          foregroundColor: color,
          child: Icon(
            expense.recurringId != null ? Icons.repeat : Icons.receipt_long,
          ),
        ),
        title: Text(
          expense.vendor ?? category?.name ?? 'Expense',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          expense.note == null ? details : '$details\n${expense.note}',
        ),
        isThreeLine: expense.note != null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              CurrencyFormatter.formatCents(
                expense.amountCents,
                currency: currency,
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (expense.attachmentPath != null)
              IconButton(
                tooltip: 'Open receipt',
                icon: const Icon(Icons.attach_file),
                onPressed: () => openWithSystem(expense.attachmentPath!),
              ),
            IconButton(
              tooltip: 'Delete expense',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Delete expense'),
                    content: const Text('This cannot be undone.'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await ref
                      .read(expensesViewModelProvider.notifier)
                      .deleteExpense(expense);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}
