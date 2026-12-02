import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/settings/app_settings_provider.dart';
import '../../features/auth/presentation/auth_providers.dart';
import '../../features/auth/presentation/widgets/user_dialogs.dart';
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

    // Phones (and very narrow desktop windows): bottom bar instead of rail.
    if (MediaQuery.sizeOf(context).width < compactWidth && items.length >= 2) {
      return _CompactShell(
        items: items,
        index: index,
        iconsOnly: iconsOnly,
        child: child,
      );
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

/// Phone layout: the first four modules in a bottom [NavigationBar]; the rest
/// and the signed-in user's menu are under "More".
class _CompactShell extends StatelessWidget {
  const _CompactShell({
    required this.items,
    required this.index,
    required this.iconsOnly,
    required this.child,
  });

  final List<AppModule> items;
  final int index;
  final bool iconsOnly;
  final Widget child;

  static const _maxPrimary = 4;

  @override
  Widget build(BuildContext context) {
    final overflow = items.length > _maxPrimary + 1;
    final primary = overflow ? items.take(_maxPrimary).toList() : items;
    final more = overflow ? items.skip(_maxPrimary).toList() : <AppModule>[];
    final selected = index < 0
        ? 0
        : index < primary.length
        ? index
        : primary.length; // a module under "More"

    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected,
        // Sideways: icons only; NavigationDestination shows the label as a
        // tooltip.
        labelBehavior: iconsOnly
            ? NavigationDestinationLabelBehavior.alwaysHide
            : NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (i) {
          if (i < primary.length) {
            context.go(primary[i].route);
          } else {
            _showMore(context, more);
          }
        },
        destinations: [
          for (final item in primary)
            NavigationDestination(
              icon: item.icon,
              selectedIcon: item.selectedIcon,
              label: item.label,
            ),
          if (overflow)
            const NavigationDestination(
              icon: Icon(Icons.more_horiz),
              label: 'More',
            ),
        ],
      ),
    );
  }

  void _showMore(BuildContext context, List<AppModule> more) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final item in more)
              ListTile(
                leading: item.icon,
                title: Text(item.label),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.go(item.route);
                },
              ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: UserMenuButton(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
