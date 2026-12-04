import 'package:flutter/material.dart';

/// Search fields are capped at this width instead of filling the row.
const searchFieldMaxWidth = 360.0;

/// A search field at [searchFieldMaxWidth], aligned to the start. Use in a
/// Column; in a Row use [SearchBox.inRow]. Both make the field shorter than
/// a form field.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.child});

  final Widget child;

  /// For a Row: takes up to [searchFieldMaxWidth], less if the row is short.
  static Widget inRow(Widget child) => Flexible(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: searchFieldMaxWidth),
      child: _Compact(child: child),
    ),
  );

  /// For a Row: fills the room left by the other children, without the
  /// [searchFieldMaxWidth] cap.
  static Widget expandedInRow(Widget child) =>
      Expanded(child: _Compact(child: child));

  /// For a Column: the full width, without the [searchFieldMaxWidth] cap.
  static Widget fullWidth(Widget child) => _Compact(child: child);

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: searchFieldMaxWidth),
      child: _Compact(child: child),
    ),
  );
}

/// Dense padding: 48 px tall instead of 56. Not lower, because the clear
/// button must stay a 48 px tap target.
class _Compact extends StatelessWidget {
  const _Compact({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 44,
            minHeight: 40,
          ),
        ),
      ),
      child: child,
    );
  }
}
