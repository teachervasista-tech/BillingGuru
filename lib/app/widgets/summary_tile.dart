import 'package:flutter/material.dart';

/// A small figure with its label, for the totals strip above a list
/// (Inventory: items and stock; Sales: gross total and payment types).
class SummaryTile extends StatelessWidget {
  const SummaryTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.emphasis = false,
    this.iconColor,
    this.selected = false,
    this.onTap,
    this.semanticsHint,
  });

  final String label;
  final String value;
  final IconData icon;

  /// The strip's main figure (e.g. the gross total): tinted background.
  final bool emphasis;

  /// Defaults to the theme's primary colour (e.g. a category's colour).
  final Color? iconColor;

  /// Outlined, e.g. the category the list is filtered to.
  final bool selected;

  /// Makes the tile a button (e.g. filter the list to this category).
  final VoidCallback? onTap;

  /// Read out after the label and value by TalkBack, for what only the
  /// icon or colour shows (e.g. "Over budget").
  final String? semanticsHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final radius = BorderRadius.circular(10);
    final tile = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: emphasis
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: radius,
        border: selected
            ? Border.all(color: colorScheme.primary, width: 2)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: iconColor ?? colorScheme.primary),
          const SizedBox(width: 6),
          // Flexible: on a narrow screen with large text the figure wraps
          // instead of overflowing.
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    // A tappable tile is announced as a button, with its selected state.
    return Semantics(
      container: true,
      button: onTap != null,
      selected: onTap != null ? selected : null,
      hint: semanticsHint,
      child: onTap == null
          ? tile
          : Material(
              type: MaterialType.transparency,
              child: InkWell(borderRadius: radius, onTap: onTap, child: tile),
            ),
    );
  }
}
