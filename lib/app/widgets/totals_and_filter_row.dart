import 'package:flutter/material.dart';

/// Summary tiles on the left and a filter (usually a chip) on the right,
/// above a screen's search field. With large text the filter moves under
/// the tiles, still on the right, so nothing overflows.
class TotalsAndFilterRow extends StatelessWidget {
  const TotalsAndFilterRow({
    super.key,
    required this.tiles,
    required this.filter,
  });

  final List<Widget> tiles;
  final Widget filter;

  @override
  Widget build(BuildContext context) {
    final tileWrap = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: tiles,
    );

    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tileWrap,
          const SizedBox(height: 4),
          Align(alignment: AlignmentDirectional.centerEnd, child: filter),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: tileWrap),
        const SizedBox(width: 8),
        filter,
      ],
    );
  }
}
