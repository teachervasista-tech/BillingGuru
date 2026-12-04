import 'package:billing_guru/core/period/date_range.dart';
import 'package:billing_guru/features/expenses/presentation/expense_providers.dart';
import 'package:billing_guru/features/expenses/presentation/screens/expenses_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  testWidgets('adding an expense lists it and updates the total', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final database = createTestDatabase();
    final container = await createTestContainer(database: database);
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ExpensesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No expenses for this period.'), findsOneWidget);

    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('expenseCategoryField')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Utilities').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('expenseAmountField')),
      '45.50',
    );
    await tester.enterText(
      find.byKey(const Key('expenseVendorField')),
      'Power Co',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Power Co'), findsOneWidget);
    expect(find.text('1 expense'), findsOneWidget);
    final total = tester.widget<Text>(find.byKey(const Key('expensesTotal')));
    expect(total.data, contains('45'));

    // The strip follows the period: this month, and the Utilities category.
    final strip = find.byKey(const Key('expensePeriodTotals'));
    expect(
      find.descendant(of: strip, matching: find.text('This month')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: strip, matching: find.text('Utilities')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: strip, matching: find.textContaining('45.50')),
      findsNWidgets(2),
    );

    // Last month had no spending: the strip relabels and drops Utilities.
    await container
        .read(expensesViewModelProvider.notifier)
        .setPeriod(PeriodPreset.lastMonth);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: strip, matching: find.text('Last month')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: strip, matching: find.text('Utilities')),
      findsNothing,
    );
    expect(
      find.descendant(of: strip, matching: find.textContaining('45.50')),
      findsNothing,
    );
  });

  testWidgets('phone with 2x text: one-line total, sideways strip, no '
      'overflow, in the screen and the add dialog', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final database = createTestDatabase();
    final container = await createTestContainer(database: database);
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const ExpensesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('addExpenseButton')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Full labels on a phone: the dialog keeps narrow margins.
    expect(find.text('Tax (optional)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('expenseCategoryField')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Utilities').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('expenseAmountField')),
      '45.50',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The total is a line, not a card; the strip scrolls sideways.
    expect(find.byKey(const Key('expensesTotal')), findsOneWidget);
    expect(find.text('By category'), findsOneWidget);
    final strip = tester.widget<SingleChildScrollView>(
      find.byKey(const Key('expensePeriodTotals')),
    );
    expect(strip.scrollDirection, Axis.horizontal);
  });
}
