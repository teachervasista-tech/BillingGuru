import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/config/app_features.dart';
import '../features/auth/domain/app_user.dart';
import '../features/cart/presentation/screens/pos_screen.dart';
import '../features/checkout/presentation/screens/checkout_screen.dart';
import '../features/customers/presentation/screens/customers_screen.dart';
import '../features/dashboard/presentation/screens/dashboard_screen.dart';
import '../features/expenses/presentation/screens/expenses_screen.dart';
import '../features/home/presentation/screens/home_screen.dart';
import '../features/inventory/presentation/screens/inventory_screen.dart';
import '../features/orders/presentation/kitchen_screen.dart';
import '../features/orders/presentation/orders_screen.dart';
import '../features/products/presentation/screens/products_screen.dart';
import '../features/reconciliation/presentation/payments_screen.dart';
import '../features/sales/presentation/screens/sales_history_screen.dart';
import '../features/settings/presentation/screens/settings_screen.dart';

/// A top-level area of the app. Adding a module = adding one entry to
/// [appModules]; the router, route guard and navigation rail all read it.
class AppModule {
  const AppModule({
    required this.id,
    required this.label,
    required this.route,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
    this.featureKey,
    this.permission,
    this.subRoutes = const [],
    this.showInNavigation = true,
  });

  final String id;
  final String label;
  final String route;
  final Widget icon;
  final Widget selectedIcon;
  final Widget Function(BuildContext context, GoRouterState state) builder;

  /// [AppFeatures] key that switches the module on/off; null = always on.
  final String? featureKey;

  /// Required [Permission]; null = every signed-in user.
  final Permission? permission;

  /// Extra routes owned by this module (guarded by the same feature key and
  /// highlighting the same navigation item).
  final List<GoRoute> subRoutes;
  final bool showInNavigation;

  bool isEnabled(AppFeatures features) =>
      featureKey == null || features.isEnabled(featureKey!);

  bool isAllowed(AppUser? user) =>
      permission == null || (user?.can(permission!) ?? false);

  /// Switched on and permitted for [user].
  bool isAvailable(AppFeatures features, AppUser? user) =>
      isEnabled(features) && isAllowed(user);

  Iterable<String> get paths => [route, ...subRoutes.map((r) => r.path)];

  bool matches(String location) =>
      paths.any((path) => location == path || location.startsWith('$path/'));
}

Widget _navAsset(String name, double size) => Image.asset(
  'assets/images/navigation/$name.png',
  width: size,
  height: size,
  fit: BoxFit.contain,
);

/// Navigation order.
final List<AppModule> appModules = [
  AppModule(
    id: 'home',
    label: 'Home',
    route: '/home',
    featureKey: AppFeatures.home,
    permission: Permission.operate,
    icon: _navAsset('home', 24),
    selectedIcon: _navAsset('home', 28),
    builder: (_, _) => const HomeScreen(),
  ),
  AppModule(
    id: 'dashboard',
    featureKey: AppFeatures.dashboard,
    permission: Permission.operate,
    label: 'Dashboard',
    route: '/dashboard',
    icon: const Icon(Icons.dashboard_outlined),
    selectedIcon: const Icon(Icons.dashboard),
    builder: (_, state) =>
        DashboardScreen(key: ValueKey(state.uri.queryParameters['refresh'])),
  ),
  AppModule(
    id: 'pos',
    label: 'PoS',
    route: '/pos',
    featureKey: AppFeatures.pos,
    permission: Permission.operate,
    icon: const Icon(Icons.point_of_sale_outlined),
    selectedIcon: const Icon(Icons.point_of_sale),
    builder: (_, _) => const PosScreen(),
    subRoutes: [
      GoRoute(
        path: '/checkout',
        name: 'Payment',
        builder: (_, _) => const CheckoutScreen(),
      ),
    ],
  ),
  AppModule(
    id: 'orders',
    label: 'Orders',
    route: '/orders',
    featureKey: AppFeatures.orders,
    permission: Permission.operate,
    icon: const Icon(Icons.table_restaurant_outlined),
    selectedIcon: const Icon(Icons.table_restaurant),
    builder: (_, _) => const OrdersScreen(),
  ),
  AppModule(
    id: 'kitchen',
    label: 'Kitchen',
    route: '/kitchen',
    featureKey: AppFeatures.kitchen,
    permission: Permission.operate,
    icon: const Icon(Icons.soup_kitchen_outlined),
    selectedIcon: const Icon(Icons.soup_kitchen),
    builder: (_, _) => const KitchenScreen(),
  ),
  AppModule(
    id: 'products',
    label: 'Products',
    route: '/products',
    featureKey: AppFeatures.products,
    permission: Permission.operate,
    icon: const Icon(Icons.inventory_2_outlined),
    selectedIcon: const Icon(Icons.inventory_2),
    builder: (_, _) => const ProductsScreen(),
  ),
  AppModule(
    id: 'customers',
    label: 'Customers',
    route: '/customers',
    featureKey: AppFeatures.customers,
    permission: Permission.operate,
    icon: const Icon(Icons.people_outline),
    selectedIcon: const Icon(Icons.people),
    builder: (_, _) => const CustomersScreen(),
  ),
  AppModule(
    id: 'sales',
    label: 'Sales',
    route: '/sales',
    featureKey: AppFeatures.sales,
    permission: Permission.operate,
    icon: const Icon(Icons.receipt_long_outlined),
    selectedIcon: const Icon(Icons.receipt_long),
    builder: (_, _) => const SalesHistoryScreen(),
  ),
  AppModule(
    id: 'payments',
    label: 'Payments',
    route: '/payments',
    featureKey: AppFeatures.payments,
    permission: Permission.operate,
    icon: const Icon(Icons.account_balance_outlined),
    selectedIcon: const Icon(Icons.account_balance),
    builder: (_, _) => const PaymentsScreen(),
  ),
  AppModule(
    id: 'expenses',
    label: 'Expenses',
    route: '/expenses',
    featureKey: AppFeatures.expenses,
    permission: Permission.manageExpenses,
    icon: const Icon(Icons.account_balance_wallet_outlined),
    selectedIcon: const Icon(Icons.account_balance_wallet),
    builder: (_, _) => const ExpensesScreen(),
  ),
  AppModule(
    id: 'inventory',
    label: 'Inventory',
    route: '/inventory',
    featureKey: AppFeatures.inventory,
    permission: Permission.operate,
    icon: const Icon(Icons.warehouse_outlined),
    selectedIcon: const Icon(Icons.warehouse),
    builder: (_, _) => const InventoryScreen(),
  ),
  AppModule(
    id: 'settings',
    label: 'Settings',
    route: '/settings',
    featureKey: AppFeatures.settings,
    permission: Permission.openSettings,
    icon: const Icon(Icons.settings_outlined),
    selectedIcon: const Icon(Icons.settings),
    builder: (_, _) => const SettingsScreen(),
  ),
];

const fallbackRoute = '/dashboard';

/// First route [user] may open: Home (if on), Dashboard, else the first
/// available module (e.g. Settings for the installer).
String landingRoute(AppFeatures features, AppUser? user) {
  for (final id in ['home', 'dashboard']) {
    final module = appModules.firstWhere((m) => m.id == id);
    if (module.isAvailable(features, user)) return module.route;
  }
  for (final module in appModules) {
    if (module.isAvailable(features, user)) return module.route;
  }
  return fallbackRoute;
}

/// Redirects disabled or forbidden modules (and their sub-routes) to the
/// user's landing route. Without a [user], restricted modules are refused.
String? moduleRouteRedirect(
  String location,
  AppFeatures features, [
  AppUser? user,
]) {
  for (final module in appModules) {
    if (module.matches(location)) {
      if (module.isAvailable(features, user)) return null;
      final landing = user == null
          ? fallbackRoute
          : landingRoute(features, user);
      return landing == location ? null : landing;
    }
  }
  return null;
}

String initialRoute(AppFeatures features, [AppUser? user]) => user == null
    ? (features.homeEnabled ? '/home' : fallbackRoute)
    : landingRoute(features, user);
