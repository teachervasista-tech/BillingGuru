import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/currency/money_input.dart';
import '../../../checkout/domain/payment.dart';
import '../../../recipes/domain/stock_unit.dart';
import '../../../../app/widgets/select_all_on_focus.dart';

/// What the stock dialog does.
enum StockAdjustmentMode {
  add,
  remove,

  /// A physical count: stock becomes the number typed.
  count,
}

class StockAdjustmentDialog extends StatefulWidget {
  const StockAdjustmentDialog({
    super.key,
    required this.productName,
    required this.currentStock,
    this.currentCostCents = 0,
    this.unit = StockUnit.pieces,
  });

  final String productName;

  /// In [unit]'s base unit (pieces, grams or millilitres).
  final int currentStock;

  /// Per piece, kg or litre.
  final int currentCostCents;
  final StockUnit unit;

  @override
  State<StockAdjustmentDialog> createState() {
    return _StockAdjustmentDialogState();
  }
}

class _StockAdjustmentDialogState extends State<StockAdjustmentDialog> {
  final _formKey = GlobalKey<FormState>();
  final _quantityController = TextEditingController();
  late final TextEditingController _costController;
  final _supplierController = TextEditingController();
  final _noteController = TextEditingController();

  StockAdjustmentMode _mode = StockAdjustmentMode.add;
  bool _wastage = false;
  bool _recordExpense = false;
  PaymentMethod _paymentMethod = PaymentMethod.cash;

  bool get _isIncrease => _mode == StockAdjustmentMode.add;
  bool get _pieces => widget.unit == StockUnit.pieces;

  @override
  void initState() {
    super.initState();
    _costController = TextEditingController(
      text: widget.currentCostCents > 0
          ? MoneyInput.format(widget.currentCostCents)
          : '',
    );
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _costController.dispose();
    _supplierController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  /// Typed quantity in base units: pieces, or kg / litres → g / ml.
  int? get _quantity => _pieces
      ? int.tryParse(_quantityController.text.trim())
      : widget.unit.parseInPriceUnits(_quantityController.text);

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final unitCost = _isIncrease
        ? MoneyInput.parse(_costController.text)
        : null;
    final note = _noteController.text.trim();

    Navigator.of(context).pop(
      StockAdjustmentResult(
        mode: _mode,
        quantity: _quantity!,
        unitCostCents: unitCost,
        supplier: _isIncrease ? _supplierController.text.trim() : null,
        recordExpense: _isIncrease && _recordExpense && (unitCost ?? 0) > 0,
        paymentMethod: _paymentMethod,
        wastage: _mode == StockAdjustmentMode.remove && _wastage,
        note: _isIncrease || note.isEmpty ? null : note,
      ),
    );
  }

  String get _title => switch (_mode) {
    StockAdjustmentMode.add => 'Add stock',
    StockAdjustmentMode.remove => 'Remove stock',
    StockAdjustmentMode.count => 'Count stock',
  };

  @override
  Widget build(BuildContext context) {
    final quantityLabel = switch (_mode) {
      StockAdjustmentMode.count => 'Counted',
      _ => 'Quantity',
    };
    return AlertDialog(
      title: Text(_title),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.productName),
                const SizedBox(height: 8),
                Text(
                  'Current stock: '
                  '${_pieces ? widget.currentStock : widget.unit.format(widget.currentStock)}',
                ),
                const SizedBox(height: 16),
                SegmentedButton<StockAdjustmentMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: StockAdjustmentMode.add,
                      icon: Icon(Icons.add),
                      label: Text('Add'),
                    ),
                    ButtonSegment(
                      value: StockAdjustmentMode.remove,
                      icon: Icon(Icons.remove),
                      label: Text('Remove'),
                    ),
                    ButtonSegment(
                      value: StockAdjustmentMode.count,
                      icon: Icon(Icons.fact_check_outlined),
                      label: Text('Count'),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _mode = selection.first;
                    });
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('stockQuantityField'),
                  controller: _quantityController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: quantityLabel,
                    prefixIcon: const Icon(Icons.numbers),
                    suffixText: _pieces ? null : widget.unit.priceUnit,
                  ),
                  keyboardType: _pieces
                      ? TextInputType.number
                      : const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: _pieces
                      ? [FilteringTextInputFormatter.digitsOnly]
                      : [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                  validator: (value) {
                    final quantity = _quantity;
                    if (_mode == StockAdjustmentMode.count) {
                      return quantity == null || quantity < 0
                          ? 'Enter what you counted.'
                          : null;
                    }

                    if (quantity == null || quantity <= 0) {
                      return 'Enter a quantity greater than zero.';
                    }

                    if (_mode == StockAdjustmentMode.remove &&
                        quantity > widget.currentStock) {
                      return 'Quantity cannot exceed current stock.';
                    }

                    return null;
                  },
                  // Adding stock: Next goes on to unit cost and supplier.
                  textInputAction: _isIncrease
                      ? TextInputAction.next
                      : TextInputAction.done,
                  // Done saves; a failed check keeps the field and keyboard open.
                  onEditingComplete: _isIncrease ? null : _submit,
                ),
                if (_mode == StockAdjustmentMode.remove)
                  CheckboxListTile(
                    key: const Key('wastageCheckbox'),
                    contentPadding: EdgeInsets.zero,
                    value: _wastage,
                    onChanged: (value) =>
                        setState(() => _wastage = value ?? false),
                    title: const Text('Wasted or spoiled'),
                    subtitle: const Text('Counts in food cost as waste.'),
                  ),
                if (!_isIncrease)
                  TextFormField(
                    key: const Key('stockNoteField'),
                    controller: _noteController,
                    decoration: const InputDecoration(
                      labelText: 'Reason (optional)',
                      prefixIcon: Icon(Icons.notes),
                    ),
                    textInputAction: TextInputAction.done,
                    onEditingComplete: _submit,
                  ),
                if (_isIncrease) ...[
                  const SizedBox(height: 12),
                  SelectAllOnFocus(
                    controller: _costController,
                    child: TextFormField(
                      key: const Key('unitCostField'),
                      controller: _costController,
                      decoration: InputDecoration(
                        labelText: _pieces
                            ? 'Unit cost (optional)'
                            : 'Cost per ${widget.unit.priceUnit} (optional)',
                        helperText: 'Updates the average cost price.',
                        prefixIcon: const Icon(Icons.shopping_bag_outlined),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: MoneyInput.formatters,
                      validator: MoneyInput.optionalValidator,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _supplierController,
                    decoration: const InputDecoration(
                      labelText: 'Supplier (optional)',
                      prefixIcon: Icon(Icons.local_shipping_outlined),
                    ),
                    textInputAction: TextInputAction.done,
                    onEditingComplete: _submit,
                  ),
                  CheckboxListTile(
                    key: const Key('recordExpenseCheckbox'),
                    contentPadding: EdgeInsets.zero,
                    value: _recordExpense,
                    onChanged: (MoneyInput.parse(_costController.text) ?? 0) > 0
                        ? (value) =>
                              setState(() => _recordExpense = value ?? false)
                        : null,
                    title: const Text('Record as stock purchase expense'),
                    subtitle: const Text('Quantity × unit cost'),
                  ),
                  if (_recordExpense)
                    DropdownButtonFormField<PaymentMethod>(
                      initialValue: _paymentMethod,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Paid by'),
                      items: [
                        for (final method in PaymentMethod.tillMethods)
                          DropdownMenuItem(
                            value: method,
                            child: Text(method.label),
                          ),
                      ],
                      onChanged: (method) => setState(
                        () => _paymentMethod = method ?? PaymentMethod.cash,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('saveStockButton'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class StockAdjustmentResult {
  const StockAdjustmentResult({
    required this.mode,
    required this.quantity,
    this.unitCostCents,
    this.supplier,
    this.recordExpense = false,
    this.paymentMethod = PaymentMethod.cash,
    this.wastage = false,
    this.note,
  });

  final StockAdjustmentMode mode;

  /// In base units; for [StockAdjustmentMode.count] the counted stock.
  final int quantity;
  final int? unitCostCents;
  final String? supplier;
  final bool recordExpense;
  final PaymentMethod paymentMethod;
  final bool wastage;
  final String? note;

  bool get isIncrease => mode == StockAdjustmentMode.add;
}
