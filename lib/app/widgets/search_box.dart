import 'package:flutter/material.dart';

/// Search fields are capped at this width instead of filling the row.
const searchFieldMaxWidth = 360.0;

/// A search field at [searchFieldMaxWidth], aligned to the start. Use in a
/// Column; in a Row use [SearchBox.inRow].
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.child});

  final Widget child;

  /// For a Row: takes up to [searchFieldMaxWidth], less if the row is short.
  static Widget inRow(Widget child) => Flexible(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: searchFieldMaxWidth),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: searchFieldMaxWidth),
      child: child,
    ),
  );
}
