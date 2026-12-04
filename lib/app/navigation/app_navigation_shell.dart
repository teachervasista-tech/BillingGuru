import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_platform.dart';
import '../../core/settings/app_settings_provider.dart';
import '../../features/auth/presentation/auth_providers.dart';
import '../../features/auth/presentation/widgets/user_dialogs.dart';
import '../../features/channels/presentation/channel_providers.dart';
import '../modules.dart';
import '../widgets/responsive.dart';

class AppNavigationShell extends ConsumerWidget {
  const AppNavigationShell({required this.child, super.key});

  final Widget child;

  /// Below this width the bottom navigation bar is used.
  static const compactWidth = 600.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final features = ref.watch(appFeaturesProvider);
    final user = ref.watch(currentUserProvider);
    // Online orders from a connector arrive while any screen is open (PC
    // with the Orders module only; nothing runs until a connector is set).
    if (features.ordersEnabled && user != null) {
      ref.watch(channelPollerProvider);
    }
    final items = [
      for (final module in appModules)
        if (module.showInNavigation && module.isAvailable(features, user))
          module,
    ];

    final currentPath = GoRouterState.of(context).uri.path;
    final index = items.indexWhere((item) => item.matches(currentPath));

    final theme = Theme.of(context);
    final iconsOnly = Breakpoints.iconsOnlyNavigation(context);
    Widget withTooltip(AppModule item, Widget icon) =>
        iconsOnly ? Tooltip(message: item.label, child: icon) : icon;

    // Phones, upright or sideways (and very narrow desktop windows): a ☰
    // drawer instead of the rail.
    final size = MediaQuery.sizeOf(context);
    final phone = AppPlatform.isMobile && size.shortestSide < compactWidth;
    if ((size.width < compactWidth || phone) && items.length >= 2) {
      return _CompactShell(items: items, index: index, child: child);
    }

    // NavigationRail needs two or more destinations; a lone module (e.g.
    // Settings for the installer with Home off) is shown as a single item.
    final Widget destinations = items.length >= 2
        ? NavigationRail(
            selectedIndex: index >= 0 ? index : 0,
            labelType: iconsOnly
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            onDestinationSelected: (index) => context.go(items[index].route),
            destinations: [
              for (final item in items)
                NavigationRailDestination(
                  icon: withTooltip(item, item.icon),
                  selectedIcon: withTooltip(item, item.selectedIcon),
                  label: Text(item.label),
                ),
            ],
          )
        : Column(
            children: [
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: InkWell(
                    onTap: () => context.go(item.route),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          IconTheme(
                            data: IconThemeData(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                            child: withTooltip(item, item.selectedIcon),
                          ),
                          if (!iconsOnly) ...[
                            const SizedBox(height: 4),
                            Text(
                              item.label,
                              style: theme.textTheme.labelMedium,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );

    return Scaffold(
      body: Row(
        children: [
          // Destinations on top, the signed-in user pinned to the bottom.
          Material(
            color: theme.colorScheme.surface,
            child: SizedBox(
              width: iconsOnly ? 72 : 88,
              child: Column(
                children: [
                  // Scrolls when the window is too short for every item.
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: IntrinsicHeight(child: destinations),
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  const UserMenuButton(),
                ],
              ),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Phone layout, upright or sideways: every module in a side drawer, opened
/// with the ☰ button at the left of each screen's app bar
/// ([ShellMenuButton]). The signed-in user's menu is at the drawer's foot.
class _CompactShell extends StatefulWidget {
  const _CompactShell({
    required this.items,
    required this.index,
    required this.child,
  });

  final List<AppModule> items;
  final int index;
  final Widget child;

  @override
  State<_CompactShell> createState() => _CompactShellState();
}

class _CompactShellState extends State<_CompactShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.items;

    return _ShellDrawerScope(
      open: () => _scaffoldKey.currentState?.openDrawer(),
      child: Scaffold(
        key: _scaffoldKey,
        body: widget.child,
        drawer: NavigationDrawer(
          key: const Key('navigationDrawer'),
          selectedIndex: widget.index >= 0 ? widget.index : null,
          onDestinationSelected: (i) {
            _scaffoldKey.currentState?.closeDrawer();
            context.go(items[i].route);
          },
          footer: const SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: UserMenuButton(),
              ),
            ),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 20, 16, 12),
              child: Text(
                'Katha Pustakam',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final item in items)
              NavigationDrawerDestination(
                icon: item.icon,
                selectedIcon: item.selectedIcon,
                label: Text(item.label),
              ),
          ],
        ),
      ),
    );
  }
}

/// Lets a screen's app bar open the phone navigation drawer, which belongs
/// to the shell's Scaffold rather than the screen's own.
class _ShellDrawerScope extends InheritedWidget {
  const _ShellDrawerScope({required this.open, required super.child});

  final VoidCallback open;

  @override
  bool updateShouldNotify(_ShellDrawerScope oldWidget) => false;
}

/// The ☰ button for a top-level screen's `AppBar.leading`. Returns null
/// (the app bar's default) when there is no navigation drawer, i.e. on
/// wide screens, where the side rail is always visible.
abstract final class ShellMenuButton {
  static Widget? maybe(BuildContext context) {
    // A dependency (not a lookup) so the screen rebuilds when a resized
    // desktop window swaps the rail for the drawer or back.
    final scope = context
        .dependOnInheritedWidgetOfExactType<_ShellDrawerScope>();
    if (scope == null) return null;
    return IconButton(
      key: const Key('openNavigationDrawer'),
      tooltip: 'Menu',
      icon: const Icon(Icons.menu),
      onPressed: scope.open,
    );
  }
}
