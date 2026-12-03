import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/widgets/responsive.dart';
import '../../data/product_category_service.dart';
import '../view_models/product_view_model.dart';

class ProductCategoryPane extends ConsumerWidget {
  const ProductCategoryPane({super.key, required this.productState});

  final ProductState productState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(productViewModelProvider.notifier);

    final colors = {
      for (final category
          in ref.watch(productCategoriesProvider).value ??
              const <ProductCategory>[])
        category.name.toLowerCase(): Color(category.color),
    };

    return CategoryNavigationPane(
      colorFor: (name) => colors[name.toLowerCase()],
      categories: productState.categories,
      categoryCounts: productState.categoryCounts,
      selectedCategory: productState.selectedCategory,
      onSelected: notifier.selectCategory,
    );
  }
}

/// Left-hand category list shared by the Products, POS and Inventory screens.
class CategoryNavigationPane extends StatelessWidget {
  const CategoryNavigationPane({
    super.key,
    required this.categories,
    required this.categoryCounts,
    required this.selectedCategory,
    required this.onSelected,
    this.colorFor,
  });

  final List<String> categories;
  final Map<String, int> categoryCounts;
  final String? selectedCategory;
  final ValueChanged<String?> onSelected;

  /// Optional color dot per category.
  final Color? Function(String category)? colorFor;

  @override
  Widget build(BuildContext context) {
    final totalItems = categoryCounts.values.fold<int>(
      0,
      (sum, count) => sum + count,
    );

    Widget entry(String label, String? category) {
      final color = category == null ? null : colorFor?.call(category);
      return ListTile(
        dense: true,
        leading: color == null
            ? null
            : CircleAvatar(radius: 6, backgroundColor: color),
        minLeadingWidth: 12,
        selected: selectedCategory == category,
        selectedTileColor: Theme.of(context).colorScheme.primaryContainer
            .withValues(alpha: 0.5),
        title: Text(label, overflow: TextOverflow.ellipsis),
        onTap: () => onSelected(category),
      );
    }

    // Phones: a horizontally scrolling row of chips above the list (use the
    // pane inside a SidePaneLayout).
    if (Breakpoints.isCompact(context)) {
      Widget chip(String label, String? category) {
        final color = category == null ? null : colorFor?.call(category);
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            avatar: color == null
                ? null
                : CircleAvatar(radius: 6, backgroundColor: color),
            label: Text(label),
            selected: selectedCategory == category,
            onSelected: (_) => onSelected(category),
          ),
        );
      }

      return Semantics(
        container: true,
        label: 'Categories',
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              chip('All ($totalItems)', null),
              for (final category in categories)
                chip('$category (${categoryCounts[category] ?? 0})', category),
            ],
          ),
        ),
      );
    }

    // A phone held sideways shares the width with products (and the PoS
    // cart): a narrower column.
    final sideways = Breakpoints.iconsOnlyNavigation(context);
    return SizedBox(
      width: sideways ? 160 : 200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Text(
              'Categories',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            // Gives the tiles their own Material so highlights and splashes
            // are not hidden behind an opaque parent background.
            child: Material(
              type: MaterialType.transparency,
              child: ListView(
                children: [
                  entry('All ($totalItems)', null),
                  for (final category in categories)
                    entry(
                      '$category (${categoryCounts[category] ?? 0})',
                      category,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
