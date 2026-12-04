import 'package:billing_guru/app/widgets/copyright_banner.dart';
import 'package:billing_guru/app/widgets/responsive.dart';
import 'package:billing_guru/app/widgets/search_box.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:billing_guru/features/expenses/presentation/screens/expenses_screen.dart';
import 'package:billing_guru/features/home/presentation/screens/home_screen.dart';
import 'package:billing_guru/features/products/data/models/product.dart';
import 'package:billing_guru/features/products/presentation/widgets/product_list_item.dart';
import 'package:billing_guru/features/reports/presentation/providers/report_providers.dart';
import 'package:billing_guru/features/sales/data/models/sale_summary.dart';
import 'package:billing_guru/features/sales/presentation/screens/sales_history_screen.dart';
import 'package:billing_guru/features/settings/presentation/widgets/business_settings_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    rootBundle.clear();
    SharedPreferences.setMockInitialValues({});
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = createTestDatabase();
    final container = await createTestContainer(
      database: database,
      user: testAdmin,
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: child),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('Home shows the business name, description and copyright', (
    tester,
  ) async {
    final container = await pump(tester, const HomeScreen());
    expect(find.text(HomeScreen.defaultDescription), findsOneWidget);
    expect(find.byType(CopyrightBanner), findsOneWidget);

    await container
        .read(appSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            business: s.business.copyWith(
              name: 'Asha Stores',
              description: 'Fresh groceries since 1998',
            ),
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('Asha Stores'), findsOneWidget);
    expect(find.text('Fresh groceries since 1998'), findsOneWidget);
  });

  testWidgets('Home card fills the width and grows downwards with text', (
    tester,
  ) async {
    final container = await pump(tester, const HomeScreen());
    final card = find.byKey(const Key('homeCard'));
    final short = tester.getSize(card);
    // The full width less the page margins, whatever the text.
    expect(short.width, greaterThan(1200 - 2 * 32 - 1));

    await container
        .read(appSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            business: s.business.copyWith(
              description: List.filled(40, 'Fresh groceries').join(' '),
            ),
          ),
        );
    await tester.pumpAndSettle();
    final long = tester.getSize(card);
    expect(long.width, short.width);
    expect(long.height, greaterThan(short.height));
  });

  for (final size in const [Size(1200, 900), Size(390, 844)]) {
    testWidgets('Dashboard period labels stay on one line at '
        '${size.width.toInt()} px', (tester) async {
      await pump(tester, const DashboardScreen(), size: size);
      final selector = find.byKey(const Key('reportPeriodSelector'));
      double lineHeight(String label) => tester
          .getSize(find.descendant(of: selector, matching: find.text(label)))
          .height;
      final oneLine = lineHeight(ReportPeriodType.today.label);

      double offset() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;

      for (final type in ReportPeriodType.values) {
        await tester.ensureVisible(
          find.descendant(of: selector, matching: find.text(type.label)),
        );
        await tester.pumpAndSettle();
        final before = offset();
        await tester.tap(
          find.descendant(of: selector, matching: find.text(type.label)),
        );
        await tester.pumpAndSettle();
        // The page stays where it was while the new period loads.
        expect(offset(), before, reason: type.label);
        expect(lineHeight(type.label), oneLine, reason: type.label);
      }
    });
  }

  testWidgets('other screens have no copyright line or page heading', (
    tester,
  ) async {
    await pump(tester, const ExpensesScreen());
    expect(find.byType(CopyrightBanner), findsNothing);
    // The search box is capped instead of filling the row.
    final search = tester.getSize(
      find.widgetWithText(TextField, 'Search expenses'),
    );
    expect(search.width, lessThanOrEqualTo(searchFieldMaxWidth));
  });

  testWidgets('PoS product row: picture, name, price and Add only', (
    tester,
  ) async {
    const product = Product(
      id: 'p1',
      shortCode: 'COF001',
      barcode: '123',
      name: 'Coffee beans',
      category: 'Beverages',
      priceCents: 1250,
      taxRate: 0,
      stockQuantity: 5,
    );
    await pump(
      tester,
      const Scaffold(
        body: ProductListItem(
          product: product,
          showAddToCart: true,
          showManagementActions: false,
        ),
      ),
    );
    expect(find.text('Coffee beans'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    expect(find.textContaining('COF001'), findsNothing);
    expect(find.textContaining('Beverages'), findsNothing);
  });

  testWidgets('sales read as a table without customer or payment', (
    tester,
  ) async {
    final sale = SaleSummary(
      id: 's1',
      invoiceNumber: 'INV-0001',
      subtotalCents: 1000,
      discountCents: 0,
      taxCents: 0,
      totalCents: 1000,
      paymentMethod: 'Card',
      createdAt: DateTime(2026, 12, 2, 9, 30),
      syncStatus: 'synced',
      customerName: 'Ravi',
    );
    await pump(
      tester,
      Scaffold(
        body: Column(
          children: [
            const SalesTableHeader(),
            SaleListTile(sale: sale),
          ],
        ),
      ),
    );
    for (final header in ['Invoice', 'Date', 'Amount']) {
      expect(find.text(header), findsOneWidget);
    }
    expect(find.text('INV-0001'), findsOneWidget);
    expect(find.textContaining('Ravi'), findsNothing);
    expect(find.textContaining('Card'), findsNothing);
  });

  testWidgets('sales table fits a small phone', (tester) async {
    final sale = SaleSummary(
      id: 's1',
      invoiceNumber: 'M1-INV-20261202-0001',
      subtotalCents: 123456789,
      discountCents: 0,
      taxCents: 0,
      totalCents: 123456789,
      paymentMethod: 'Cash',
      createdAt: DateTime(2026, 12, 2, 9, 30),
      syncStatus: 'synced',
    );
    await pump(
      tester,
      Scaffold(
        body: Column(
          children: [
            const SalesTableHeader(),
            SaleListTile(sale: sale),
          ],
        ),
      ),
      size: const Size(360, 800),
    );
    // Overflow would have failed the test; Reprint lives in the View dialog.
    expect(find.byTooltip('Reprint receipt'), findsNothing);
    expect(find.byTooltip('View sale'), findsOneWidget);
    expect(find.text('2.12.26 09:30'), findsOneWidget);
  });

  group('icons-only navigation', () {
    Future<bool> iconsOnlyAt(WidgetTester tester, Size size) async {
      late bool result;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              result = Breakpoints.iconsOnlyNavigation(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return result;
    }

    testWidgets('phone sideways: icons only', (tester) async {
      expect(await iconsOnlyAt(tester, const Size(800, 400)), isTrue);
      expect(await iconsOnlyAt(tester, const Size(400, 800)), isFalse);
    });

    testWidgets('tablet sideways keeps labels', (tester) async {
      expect(await iconsOnlyAt(tester, const Size(1280, 800)), isFalse);
    });

    testWidgets(
      'desktop keeps labels',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        expect(await iconsOnlyAt(tester, const Size(800, 400)), isFalse);
      },
    );
  });

  testWidgets('Add expense offers the camera on a phone', (tester) async {
    await pump(tester, const ExpensesScreen());
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('expenseTakePhoto')), findsOneWidget);
  });

  testWidgets(
    'Add expense has no camera button on the PC',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await pump(tester, const ExpensesScreen());
      await tester.tap(find.text('Add expense'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('expenseTakePhoto')), findsNothing);
    },
  );

  testWidgets('Business tab saves the description and keeps the logo source', (
    tester,
  ) async {
    final container = await pump(
      tester,
      const Scaffold(body: BusinessSettingsTab()),
      size: const Size(1200, 2400),
    );
    await container
        .read(appSettingsProvider.notifier)
        .update((s) => s.copyWith(receiptLogoSource: 'custom'));
    await tester.enterText(
      find.byKey(const Key('businessDescriptionField')),
      'Open every day',
    );
    await tester.tap(find.text('Save business settings'));
    await tester.pumpAndSettle();

    final settings = container.read(appSettingsProvider);
    expect(settings.business.description, 'Open every day');
    expect(settings.receiptLogoSource, 'custom');
  });
}
