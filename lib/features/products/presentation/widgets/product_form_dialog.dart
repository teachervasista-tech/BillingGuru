import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/tax/gst.dart';

import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/currency/money_input.dart';
import 'package:billing_guru/core/storage/product_image_storage.dart';
import 'package:billing_guru/core/tax/tax_rate_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../recipes/presentation/recipe_dialog.dart';
import '../../data/models/product.dart';
import '../../data/product_category_service.dart';
import '../view_models/product_view_model.dart';
import 'product_image_picker.dart';
import '../../../../app/widgets/select_all_on_focus.dart';

class ProductFormDialog extends ConsumerStatefulWidget {
  const ProductFormDialog({super.key, this.product});

  final Product? product;

  bool get isEditing => product != null;

  @override
  ConsumerState<ProductFormDialog> createState() {
    return _ProductFormDialogState();
  }
}

class _ProductFormDialogState extends ConsumerState<ProductFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _barcodeController;
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _costController;
  late final TextEditingController _taxController;
  late final TextEditingController _stockController;
  late final TextEditingController _categoryController;
  late final TextEditingController _shortCodeController;
  final _categoryFocusNode = FocusNode();

  late final TextEditingController _hsnController;
  late int _gstRateBp;
  late bool _priceIncludesTax;
  late bool _trackStock;
  late ProductKind _kind;
  late StockUnit _unit;

  bool _isSaving = false;
  bool _hasAddedProduct = false;
  String? _imagePath;

  @override
  void initState() {
    super.initState();

    final product = widget.product;

    _imagePath = widget.product?.imagePath;

    _barcodeController = TextEditingController(text: product?.barcode ?? '');

    _nameController = TextEditingController(text: product?.name ?? '');

    _priceController = TextEditingController(
      text: product == null
          ? ''
          : (product.priceCents / 100).toStringAsFixed(2),
    );

    _costController = TextEditingController(
      text: product == null || product.costPriceCents == 0
          ? ''
          : (product.costPriceCents / 100).toStringAsFixed(2),
    );

    _taxController = TextEditingController(
      text:
          product?.taxRate.toString() ??
          ref.read(defaultTaxRateProvider).toString(),
    );

    _stockController = TextEditingController(
      text: product?.stockQuantity.toString() ?? '0',
    );

    final gst = ref.read(appSettingsProvider).gst;
    _hsnController = TextEditingController(text: product?.hsnSac ?? '');
    _gstRateBp = product?.gstRateBp ?? gst.defaultRateBp;
    _priceIncludesTax = product?.priceIncludesTax ?? gst.pricesIncludeTax;
    _trackStock = product?.trackStock ?? true;
    _kind = product?.kind ?? ProductKind.item;
    _unit = product?.unit ?? StockUnit.pieces;

    _categoryController = TextEditingController(text: product?.category ?? '');
    _shortCodeController = TextEditingController(
      text: product?.shortCode ?? '',
    );
  }

  @override
  void dispose() {
    _barcodeController.dispose();
    _nameController.dispose();
    _priceController.dispose();
    _costController.dispose();
    _taxController.dispose();
    _hsnController.dispose();
    _stockController.dispose();
    _categoryController.dispose();
    _categoryFocusNode.dispose();
    _shortCodeController.dispose();
    super.dispose();
  }

  bool get _isBlankAddForm {
    return _nameController.text.trim().isEmpty &&
        _categoryController.text.trim().isEmpty &&
        _shortCodeController.text.trim().isEmpty &&
        _barcodeController.text.trim().isEmpty &&
        _priceController.text.trim().isEmpty &&
        _costController.text.trim().isEmpty &&
        (_stockController.text.trim().isEmpty ||
            _stockController.text.trim() == '0') &&
        _taxController.text.trim() ==
            ref.read(defaultTaxRateProvider).toString() &&
        _imagePath == null;
  }

  Future<void> _saveProduct({bool closeAfterSave = false}) async {
    if (closeAfterSave && _hasAddedProduct && _isBlankAddForm) {
      Navigator.of(context).pop(true);
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    final priceCents = _parsePriceToCents(_priceController.text);
    final costText = _costController.text.trim();
    final costPriceCents = costText.isEmpty ? 0 : _parsePriceToCents(costText);

    final gstEnabled = ref.read(appSettingsProvider).gst.enabled;
    final gstFields = gstEnabled
        ? ProductGstFields(
            hsnSac: _hsnController.text.trim(),
            rateBp: _gstRateBp,
            cessBp: widget.product?.cessRateBp ?? 0,
            priceIncludesTax: _priceIncludesTax,
          )
        : null;
    final taxRate = gstEnabled
        ? _gstRateBp ~/ 100
        : int.parse(_taxController.text.trim());

    final stockQuantity = int.parse(_stockController.text.trim());

    setState(() {
      _isSaving = true;
    });

    final productViewModel = ref.read(productViewModelProvider.notifier);

    final bool success;

    if (widget.product == null) {
      success = await productViewModel.addProduct(
        shortCode: _shortCodeController.text,
        barcode: _barcodeController.text,
        name: _nameController.text,
        category: _categoryController.text,
        priceCents: priceCents,
        taxRate: taxRate,
        stockQuantity: stockQuantity,
        imagePath: _imagePath,
        costPriceCents: costPriceCents,
        gst: gstFields,
        trackStock: _trackStock || _kind == ProductKind.ingredient,
        kind: _kind,
        unit: _unit,
      );
    } else {
      final oldImagePath = widget.product?.imagePath;
      success = await productViewModel.updateProduct(
        product: widget.product!,
        shortCode: _shortCodeController.text,
        barcode: _barcodeController.text,
        name: _nameController.text,
        category: _categoryController.text,
        priceCents: priceCents,
        taxRate: taxRate,
        stockQuantity: stockQuantity,
        imagePath: _imagePath,
        costPriceCents: costPriceCents,
        gst: gstFields,
        trackStock: _trackStock || _kind == ProductKind.ingredient,
        kind: _kind,
        unit: _unit,
      );
      if (success && oldImagePath != null && oldImagePath != _imagePath) {
        await ProductImageStorage.deleteImage(oldImagePath);
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isSaving = false;
    });

    if (success) {
      if (widget.isEditing) {
        Navigator.of(context).pop(true);
        return;
      }

      if (closeAfterSave) {
        Navigator.of(context).pop(true);
        return;
      }

      _formKey.currentState?.reset();
      _barcodeController.clear();
      _nameController.clear();
      _priceController.clear();
      _costController.clear();
      _taxController.text = ref.read(defaultTaxRateProvider).toString();
      _hsnController.clear();
      _stockController.text = '0';
      _categoryController.clear();
      _shortCodeController.clear();
      setState(() {
        _hasAddedProduct = true;
        _imagePath = null;
      });
      return;
    }

    final error = ref.read(productViewModelProvider).error;
    debugPrint('Unable to save product: ${error ?? 'Unknown error'}');
  }

  int _parsePriceToCents(String value) {
    final normalized = value.trim().replaceAll(',', '.');
    final price = double.parse(normalized);
    return (price * 100).round();
  }

  String? _requiredValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'This field is required.';
    }

    return null;
  }

  String? _positiveIntegerValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'This field is required.';
    }

    final parsed = int.tryParse(value.trim());

    if (parsed == null || parsed < 0) {
      return 'Enter a valid non-negative whole number.';
    }

    return null;
  }

  String? _optionalPriceValidator(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return _priceValidator(value);
  }

  String? _priceValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Price is required.';
    }

    final normalized = value.trim().replaceAll(',', '.');
    final parsed = double.tryParse(normalized);

    if (parsed == null || parsed < 0) {
      return 'Enter a valid price.';
    }

    return null;
  }

  Widget _ordered(double order, Widget child) {
    return FocusTraversalOrder(order: NumericFocusOrder(order), child: child);
  }

  /// Category input that suggests existing categories as the user types.
  Widget _buildCategoryField(List<String> categories) {
    return RawAutocomplete<String>(
      textEditingController: _categoryController,
      focusNode: _categoryFocusNode,
      optionsBuilder: (textEditingValue) {
        final query = textEditingValue.text.trim().toLowerCase();
        return categories.where((category) {
          final lower = category.toLowerCase();
          return lower != query && lower.contains(query);
        });
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          scrollPhysics: const NeverScrollableScrollPhysics(),
          decoration: const InputDecoration(
            labelText: 'Category',
            hintText: 'Example: Beverages',
            prefixIcon: Icon(Icons.category_outlined),
          ),
          validator: _requiredValidator,
          textInputAction: TextInputAction.next,
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220, maxWidth: 450),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options.elementAt(index);
                  final highlighted =
                      AutocompleteHighlightedOption.of(context) == index;
                  return ListTile(
                    dense: true,
                    selected: highlighted,
                    leading: const Icon(Icons.category_outlined, size: 18),
                    title: Text(option),
                    onTap: () => onSelected(option),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _gstFields(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextFormField(
                key: const Key('hsnField'),
                controller: _hsnController,
                decoration: const InputDecoration(
                  labelText: 'HSN / SAC code',
                  prefixIcon: Icon(Icons.qr_code_outlined),
                ),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return null;
                  return const {4, 6, 8}.contains(text.length)
                      ? null
                      : 'Use 4, 6 or 8 digits.';
                },
                textInputAction: TextInputAction.next,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 140,
              child: DropdownButtonFormField<int>(
                key: const Key('gstRateField'),
                initialValue: _gstRateBp,
                decoration: const InputDecoration(labelText: 'GST rate'),
                items: [
                  for (final bp in {
                    ...gstRateChoicesBp,
                    _gstRateBp,
                  }.toList()..sort())
                    DropdownMenuItem(value: bp, child: Text(formatRateBp(bp))),
                ],
                onChanged: (value) =>
                    setState(() => _gstRateBp = value ?? _gstRateBp),
              ),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Price includes GST'),
          value: _priceIncludesTax,
          onChanged: (value) => setState(() => _priceIncludesTax = value),
        ),
      ],
    );
  }

  /// Restaurant: sold item or ingredient, what stock is counted in, and the
  /// recipe of an existing dish.
  Widget _restaurantFields(BuildContext context) {
    final product = widget.product;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: DropdownButtonFormField<ProductKind>(
                key: const Key('productKindField'),
                initialValue: _kind,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  for (final kind in ProductKind.values)
                    DropdownMenuItem(value: kind, child: Text(kind.label)),
                ],
                onChanged: (value) =>
                    setState(() => _kind = value ?? ProductKind.item),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: DropdownButtonFormField<StockUnit>(
                key: const Key('productUnitField'),
                initialValue: _unit,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Stock counted in',
                ),
                items: const [
                  DropdownMenuItem(
                    value: StockUnit.pieces,
                    child: Text('Pieces'),
                  ),
                  DropdownMenuItem(
                    value: StockUnit.grams,
                    child: Text('Grams (cost per kg)'),
                  ),
                  DropdownMenuItem(
                    value: StockUnit.millilitres,
                    child: Text('Millilitres (cost per litre)'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _unit = value ?? StockUnit.pieces),
              ),
            ),
          ],
        ),
        if (_kind == ProductKind.ingredient)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Ingredients are not sold at the PoS; recipes use them.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (product != null && _kind == ProductKind.item)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('editRecipeButton'),
              onPressed: () => showRecipeDialog(context, product),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('Recipe and food cost'),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isEditing ? 'Edit product' : 'Add product';
    final categories = <String>[
      for (final category
          in ref.watch(productCategoriesProvider).value ??
              const <ProductCategory>[])
        if (category.isActive) category.name,
    ];

    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 450,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Form(
            key: _formKey,
            // Top padding keeps the first field's floating label in view.
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ordered(
                    1,
                    TextFormField(
                      controller: _nameController,
                      autofocus: true,
                      scrollPhysics: const NeverScrollableScrollPhysics(),
                      decoration: const InputDecoration(
                        labelText: 'Product name',
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                      validator: _requiredValidator,
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ordered(2, _buildCategoryField(categories)),
                  const SizedBox(height: 12),
                  // Last in the keyboard order: Next goes from Category on
                  // to the text fields below instead of the Choose image
                  // button (Tab still reaches it after Stock quantity).
                  _ordered(
                    100,
                    ProductImagePicker(
                      imagePath: _imagePath,
                      onImageChanged: (imagePath) {
                        setState(() {
                          _imagePath = imagePath;
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 20),
                  _ordered(
                    4,
                    TextFormField(
                      controller: _shortCodeController,
                      scrollPhysics: const NeverScrollableScrollPhysics(),
                      decoration: const InputDecoration(
                        labelText: 'Short code',
                        hintText: 'Example: COF001',
                        prefixIcon: Icon(Icons.code),
                      ),
                      textCapitalization: TextCapitalization.characters,
                      validator: (value) {
                        final shortCode = value?.trim() ?? '';

                        if (shortCode.isEmpty) {
                          return 'Short code is required.';
                        }

                        if (shortCode.length > 20) {
                          return 'Short code must be 20 characters or less.';
                        }

                        if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(shortCode)) {
                          return 'Use letters, numbers, hyphens, or underscores.';
                        }

                        return null;
                      },
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ordered(
                    5,
                    TextFormField(
                      controller: _barcodeController,
                      scrollPhysics: const NeverScrollableScrollPhysics(),
                      decoration: const InputDecoration(
                        labelText: 'Barcode (optional)',
                        hintText: 'Leave blank if not available',
                        prefixIcon: Icon(Icons.qr_code),
                      ),
                      validator: (value) {
                        final barcode = value?.trim() ?? '';

                        if (barcode.isEmpty) {
                          return null;
                        }

                        if (barcode.length > 100) {
                          return 'Barcode must be 100 characters or less.';
                        }

                        return null;
                      },
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ordered(
                    6,
                    SelectAllOnFocus(
                      controller: _priceController,
                      child: TextFormField(
                        controller: _priceController,
                        scrollPhysics: const NeverScrollableScrollPhysics(),
                        decoration: InputDecoration(
                          labelText: 'Price',
                          hintText: 'Example: 2.99',
                          prefixIcon: SizedBox(
                            width: 48,
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                ref.watch(currencyProvider).symbol,
                                key: const Key('priceCurrencySymbol'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: MoneyInput.formatters,
                        validator: _priceValidator,
                        textInputAction: TextInputAction.next,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ordered(
                    6.5,
                    SelectAllOnFocus(
                      controller: _costController,
                      child: TextFormField(
                        key: const Key('costPriceField'),
                        controller: _costController,
                        scrollPhysics: const NeverScrollableScrollPhysics(),
                        decoration: const InputDecoration(
                          labelText: 'Cost price (optional)',
                          hintText:
                              'Purchase cost per unit, for profit reports',
                          prefixIcon: Icon(Icons.shopping_bag_outlined),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: MoneyInput.formatters,
                        validator: _optionalPriceValidator,
                        textInputAction: TextInputAction.next,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (ref.watch(appSettingsProvider).gst.enabled)
                    _ordered(7, _gstFields(context))
                  else
                    _ordered(
                      7,
                      SelectAllOnFocus(
                        controller: _taxController,
                        child: TextFormField(
                          controller: _taxController,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          decoration: const InputDecoration(
                            labelText: 'Tax rate (%)',
                            prefixIcon: Icon(Icons.percent),
                          ),
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          validator: _positiveIntegerValidator,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  _ordered(
                    8,
                    SelectAllOnFocus(
                      controller: _stockController,
                      child: TextFormField(
                        controller: _stockController,
                        scrollPhysics: const NeverScrollableScrollPhysics(),
                        decoration: const InputDecoration(
                          labelText: 'Stock quantity',
                          prefixIcon: Icon(Icons.inventory_2_outlined),
                        ),
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: _positiveIntegerValidator,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) {
                          if (!_isSaving) {
                            _saveProduct();
                          }
                        },
                      ),
                    ),
                  ),
                  _ordered(
                    9,
                    SwitchListTile(
                      key: const Key('trackStockSwitch'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Track stock'),
                      subtitle: const Text(
                        'Off for dishes made to order: they can always be '
                        'sold.',
                      ),
                      value: _trackStock,
                      onChanged: (value) => setState(() => _trackStock = value),
                    ),
                  ),
                  if (ref.watch(appFeaturesProvider).restaurantEnabled)
                    _ordered(10, _restaurantFields(context)),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving
              ? null
              : () {
                  Navigator.of(context).pop(_hasAddedProduct);
                },
          child: Text(_hasAddedProduct ? 'Close' : 'Cancel'),
        ),
        if (!widget.isEditing)
          OutlinedButton.icon(
            onPressed: _isSaving
                ? null
                : () => _saveProduct(closeAfterSave: true),
            icon: const Icon(Icons.save),
            label: const Text('Save and close'),
          ),
        FilledButton.icon(
          onPressed: _isSaving ? null : _saveProduct,
          icon: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(widget.isEditing ? Icons.save : Icons.add),
          label: Text(widget.isEditing ? 'Update' : 'Add more products'),
        ),
      ],
    );
  }
}
