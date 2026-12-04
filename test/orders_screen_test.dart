import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/features/orders/data/order_service.dart';
import 'package:billing_guru/features/orders/domain/restaurant.dart';
import 'package:billing_guru/features/orders/presentation/kitchen_screen.dart';
import 'package:billing_guru/features/orders/presentation/order_providers.dart';
import 'package:billing_guru/features/orders/presentation/orders_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  Future<(AppDatabase, ProviderContainer)> setup(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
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
    return (database, container);
  }

  /// Lets database work finish outside the fake clock, then redraws.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(Durations.long2));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Durations.long2));
    await tester.pump();
  }

  testWidgets('tapping a free table starts an order and opens the PoS', (
    tester,
  ) async {
    final (database, container) = await setup(tester);
    final service = OrderService(database: database);
    await tester.runAsync(() async {
      await service.saveTable(name: 'T1', area: 'Hall');
      await service.saveTable(name: 'T2', area: 'Hall');
      final busy = await service.create(
        type: OrderType.dineIn,
        table: (await service.tables()).last,
      );
      await service.saveLines(busy.id, [
        const OrderLineDraft(
          productId: 'Test-001',
          productName: 'Coffee',
          unitPriceCents: 1500,
          quantity: 2,
        ),
      ]);
    });

    final router = GoRouter(
      initialLocation: '/orders',
      routes: [
        GoRoute(path: '/orders', builder: (_, _) => const OrdersScreen()),
        GoRoute(
          path: '/pos',
          builder: (_, _) => const Scaffold(body: Text('PoS screen')),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settle(tester);

    expect(find.text('Hall'), findsOneWidget);
    expect(find.text('Free'), findsOneWidget);
    expect(find.textContaining('30.00'), findsOneWidget);

    await tester.tap(find.text('T1'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('PoS screen'), findsOneWidget);
    final active = container.read(activeOrderProvider);
    expect(active?.tableName, 'T1');
    expect(active?.type, OrderType.dineIn);
  });

  testWidgets('the kitchen screen moves a ticket on when tapped', (
    tester,
  ) async {
    final (database, container) = await setup(tester);
    final service = OrderService(database: database);
    late Kot kot;
    await tester.runAsync(() async {
      final order = await service.create(type: OrderType.takeaway);
      kot = (await service.sendToKitchen(
        order.id,
        drafts: const [
          OrderLineDraft(
            productId: 'Test-001',
            productName: 'Coffee',
            unitPriceCents: 1500,
            quantity: 2,
            notes: 'extra hot',
          ),
        ],
      )).single;
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: KitchenScreen()),
      ),
    );
    await settle(tester);

    expect(find.text('New (1)'), findsOneWidget);
    expect(find.text('2 × Coffee'), findsOneWidget);
    expect(find.text('extra hot'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('kot-${kot.id}')));
    await settle(tester);
    expect(find.text('Preparing (1)'), findsOneWidget);
    expect(find.text('New (0)'), findsOneWidget);

    // Stop the refresh timer before the test ends.
    await tester.pumpWidget(const SizedBox());
  });
}
