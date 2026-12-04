import 'package:flutter/material.dart';

import '../../core/config/app_platform.dart';

/// Layout breakpoints shared by every screen. One code base serves Windows
/// windows, Android tablets and Android phones.
abstract final class Breakpoints {
  /// Below this width (logical pixels) a screen uses its phone layout.
  static const compact = 600.0;

  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < compact;

  /// Phones, or any screen with large text (Android font size ≥ ~130%):
  /// side-by-side controls should stack.
  static bool isCompactOrLargeText(BuildContext context) =>
      isCompact(context) || MediaQuery.textScalerOf(context).scale(1) > 1.3;

  /// A phone held sideways (not a tablet): navigation and tabs show icons
  /// only, with the label as a tooltip (long-press, or hover with a mouse).
  static bool iconsOnlyNavigation(BuildContext context) {
    if (!AppPlatform.isMobile) return false;
    final size = MediaQuery.sizeOf(context);
    return size.width > size.height && size.shortestSide < compact;
  }

  /// Outer padding of a screen body: kept small so lists get the room;
  /// tighter on phones.
  static EdgeInsets pagePadding(BuildContext context) =>
      EdgeInsets.all(isCompact(context) ? 8 : 16);
}

/// For a screen laid out as a header above an `Expanded` list. When the
/// available height is below [minHeight] (a phone in landscape, or Android's
/// large font sizes making the header tall), the whole screen scrolls and
/// the list gets [minHeight] of room, instead of overflowing.
class ScrollWhenShort extends StatelessWidget {
  const ScrollWhenShort({super.key, required this.child, this.minHeight = 480});

  final Widget child;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    // Larger text needs proportionally more room for the same header.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    final needed = minHeight * scale;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) return child;
        final fits = constraints.maxHeight >= needed;
        // Always the same widgets, scrolling on or off: swapping the tree
        // when the keyboard opens (which makes the screen short) would
        // rebuild the focused search field, drop its focus and close the
        // keyboard again.
        return SingleChildScrollView(
          physics: fits ? const NeverScrollableScrollPhysics() : null,
          child: SizedBox(
            height: fits ? constraints.maxHeight : needed,
            child: child,
          ),
        );
      },
    );
  }
}

/// A side pane next to [child] on wide screens; on phones the pane goes on
/// top (it should then render as a horizontal strip) and [child] fills the
/// rest of the height.
class SidePaneLayout extends StatelessWidget {
  const SidePaneLayout({super.key, required this.pane, required this.child});

  final Widget? pane;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pane = this.pane;
    if (pane == null) return child;
    if (Breakpoints.isCompact(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          pane,
          const Divider(height: 1),
          Expanded(child: child),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pane,
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(child: child),
      ],
    );
  }
}
