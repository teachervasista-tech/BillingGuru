import 'package:billing_guru/features/cart/presentation/screens/pos_screen.dart';
import 'package:billing_guru/features/cart/presentation/view_models/cart_view_model.dart';
import 'package:billing_guru/features/products/data/models/product.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  testWidgets('phone: Checkout closes the cart sheet; paying returns to PoS', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final database = createTestDatabase();
    addTearDown(database.close);
    final container = (await tester.runAsync(
      () => createTestContainer(database: database, user: testAdmin),
    ))!;
    addTearDown(container.dispose);

    container
        .read(cartProvider.notifier)
        .addProduct(
          const Product(
            id: 'tea',
            shortCode: 'TEA',
            barcode: '',
            name: 'Tea',
            category: '',
            priceCents: 200,
            taxRate: 0,
            stockQuantity: 20,
          ),
        );

    final router = GoRouter(
      initialLocation: '/pos',
      routes: [
        GoRoute(path: '/pos', builder: (_, _) => const PosScreen()),
        GoRoute(
          path: '/checkout',
          builder: (context, _) => Scaffold(
            body: TextButton(
              // Stands in for a completed payment (CheckoutScreen goes to
              // /pos after paying).
              onPressed: () => context.go('/pos'),
              child: const Text('Paid'),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await settle();

    await tester.tap(find.byKey(const Key('openCart')));
    await settle();
    expect(find.text('Current Cart'), findsOneWidget);

    await tester.tap(find.text('Checkout'));
    await settle();
    expect(find.text('Current Cart'), findsNothing, reason: 'sheet closed');
    expect(find.text('Paid'), findsOneWidget);

    await tester.tap(find.text('Paid'));
    await settle();
    expect(find.byKey(const Key('openCart')), findsOneWidget);
    expect(find.text('Current Cart'), findsNothing);
  });

  testWidgets(
    'phone sideways: the cart is a third column beside categories and products',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(891, 411);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final database = createTestDatabase();
      addTearDown(database.close);
      final container = (await tester.runAsync(
        () => createTestContainer(database: database, user: testAdmin),
      ))!;
      addTearDown(container.dispose);

      container
          .read(cartProvider.notifier)
          .addProduct(
            const Product(
              id: 'tea',
              shortCode: 'TEA',
              barcode: '',
              name: 'Masala Tea',
              category: '',
              priceCents: 200,
              taxRate: 0,
              stockQuantity: 20,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: GoRouter(
              initialLocation: '/pos',
              routes: [
                GoRoute(path: '/pos', builder: (_, _) => const PosScreen()),
              ],
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      await settle();
      expect(find.byKey(const Key('openCart')), findsNothing, reason: 'no bar');
      // The cart column is the right-most 300 px, items and Checkout in it.
      const cartLeft = 891 - 300;
      expect(
        tester.getCenter(find.text('Masala Tea').last).dx,
        greaterThan(cartLeft),
      );
      expect(tester.getCenter(find.text('Checkout')).dx, greaterThan(cartLeft));
      expect(find.text('Categories'), findsOneWidget);
      expect(tester.getCenter(find.text('Categories')).dx, lessThan(160));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
