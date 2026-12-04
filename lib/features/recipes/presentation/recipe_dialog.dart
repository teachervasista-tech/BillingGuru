import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency/currency_formatter.dart';
import '../../../core/currency/currency_provider.dart';
import '../../../core/sync/sync_outbox.dart';
import '../../products/data/models/product.dart';
import '../data/recipe_service.dart';
import 'recipe_providers.dart';

/// Edit what one portion of [product] uses; shows the dish cost, food cost
/// percentage and margin as you type. Returns true when saved.
Future<bool> showRecipeDialog(BuildContext context, Product product) async {
  return await showDialog<bool>(
        context: context,
        builder: (_) => RecipeDialog(product: product),
      ) ??
      false;
}

class RecipeDialog extends ConsumerStatefulWidget {
  const RecipeDialog({required this.product, super.key});

  final Product product;

  @override
  ConsumerState<RecipeDialog> createState() => _RecipeDialogState();
}

class _Row {
  _Row(this.ingredient, String quantity)
    : controller = TextEditingController(text: quantity);

  IngredientOption? ingredient;
  final TextEditingController controller;

  double get quantity =>
      double.tryParse(controller.text.trim().replaceAll(',', '.')) ?? 0;
}

class _RecipeDialogState extends ConsumerState<RecipeDialog> {
  List<IngredientOption>? _options;
  final _rows = <_Row>[];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = ref.read(recipeServiceProvider);
    final options = await service.ingredients(excludeId: widget.product.id);
    final lines = await service.recipe(widget.product.id);
    if (!mounted) return;
    setState(() {
      _options = options;
      for (final line in lines) {
        _rows.add(
          _Row(
            options.where((o) => o.id == line.ingredientId).firstOrNull,
            _number(line.quantity),
          ),
        );
      }
      if (_rows.isEmpty) _rows.add(_Row(null, ''));
    });
  }

  static String _number(double value) => value == value.roundToDouble()
      ? value.round().toString()
      : value.toString();

  @override
  void dispose() {
    for (final row in _rows) {
      row.controller.dispose();
    }
    super.dispose();
  }

  int get _cost => _rows.fold(0, (sum, row) {
    final ing = row.ingredient;
    return ing == null
        ? sum
        : sum + ing.unit.costOf(row.quantity, ing.costCents);
  });

  Future<void> _save() async {
    setState(() => _saving = true);
    await ref.read(recipeServiceProvider).saveRecipe(widget.product.id, [
      for (final row in _rows)
        if (row.ingredient != null && row.quantity > 0)
          (row.ingredient!.id, row.quantity),
    ]);
    ref.invalidate(productsWithRecipesProvider);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = ref.watch(currencyProvider);
    String money(int cents) =>
        CurrencyFormatter.formatCents(cents, currency: currency);
    final options = _options;
    final price = widget.product.priceCents;
    final cost = _cost;
    final percent = price == 0 ? 0 : cost * 100 / price;
    // Recipes come from the PC; a paired phone only shows them.
    final readOnly = SyncOutbox.enabled;

    return AlertDialog(
      title: Text('Recipe: ${widget.product.name}'),
      content: SizedBox(
        width: 560,
        child: options == null
            ? const LinearProgressIndicator()
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      readOnly
                          ? 'What one portion uses. Recipes are edited on '
                                'the PC.'
                          : 'What one portion uses. Selling it takes these '
                                'out of stock.',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (options.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          'No ingredients yet. Add products of type '
                          '"Ingredient" (or products that track stock) first.',
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    for (final (i, row) in _rows.indexed)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 5,
                              child: DropdownButtonFormField<IngredientOption>(
                                key: Key('recipeIngredient-$i'),
                                initialValue: row.ingredient,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Ingredient',
                                ),
                                items: [
                                  for (final o in options)
                                    DropdownMenuItem(
                                      value: o,
                                      child: Text(
                                        o.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: readOnly
                                    ? null
                                    : (v) => setState(() => row.ingredient = v),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 3,
                              child: TextField(
                                key: Key('recipeQuantity-$i'),
                                controller: row.controller,
                                readOnly: readOnly,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText: 'Quantity',
                                  suffixText: row.ingredient?.unit.symbol,
                                  helperText: row.ingredient == null
                                      ? null
                                      : money(
                                          row.ingredient!.unit.costOf(
                                            row.quantity,
                                            row.ingredient!.costCents,
                                          ),
                                        ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            if (!readOnly)
                              IconButton(
                                tooltip: 'Remove',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  _rows.removeAt(i).controller.dispose();
                                }),
                              ),
                          ],
                        ),
                      ),
                    if (!readOnly)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const Key('addRecipeLineButton'),
                          onPressed: () =>
                              setState(() => _rows.add(_Row(null, ''))),
                          icon: const Icon(Icons.add),
                          label: const Text('Add ingredient'),
                        ),
                      ),
                    const Divider(),
                    Text(
                      'Cost per portion: ${money(cost)}',
                      key: const Key('recipeCost'),
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      'Price ${money(price)} · food cost '
                      '${percent.toStringAsFixed(1)}% · margin '
                      '${money(price - cost)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: percent > 40 ? theme.colorScheme.error : null,
                      ),
                    ),
                    if (options.any((o) => o.costCents == 0))
                      Text(
                        'Ingredients without a cost price count as free. '
                        'Receive stock with a unit cost to set it.',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(readOnly ? 'Close' : 'Cancel'),
        ),
        if (!readOnly)
          FilledButton(
            key: const Key('saveRecipeButton'),
            onPressed: options == null || _saving ? null : _save,
            child: const Text('Save recipe'),
          ),
      ],
    );
  }
}
