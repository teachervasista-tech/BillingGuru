import '../../../../core/settings/app_settings_provider.dart';
import '../../../cart/presentation/view_models/bill_totals_provider.dart';
import '../widgets/buyer_gstin_field.dart';

import 'package:billing_guru/core/currency/currency_formatter.dart';
import 'package:billing_guru/core/currency/currency_provider.dart';
import 'package:billing_guru/core/tax/tax_rate_provider.dart';
import 'package:billing_guru/core/printing/receipt_business_details_provider.dart';
import 'package:billing_guru/core/printing/receipt_logo.dart';
import 'package:billing_guru/core/printing/receipt_paper_size.dart';
import 'package:billing_guru/core/printing/receipt_printer_dialog.dart';
import 'package:billing_guru/core/printing/receipt_template_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../cart/presentation/view_models/cart_view_model.dart';
import '../../domain/payment.dart';
import '../../domain/payment_option.dart';
import '../../domain/sale_payment.dart';
import '../widgets/upi_qr_card.dart';
import '../../domain/sale.dart';
import '../providers/payment_options_provider.dart';
import '../view_models/checkout_view_model.dart';
import '../../../../app/navigation/app_navigation_shell.dart';

class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  String? _selectedOptionId;

  final _tendered = TextEditingController();
  final _reference = TextEditingController();
  final _partAmount = TextEditingController();

  /// Part payments entered so far when the bill is split.
  final List<PaymentEntry> _parts = [];
  bool _splitting = false;

  @override
  void dispose() {
    _tendered.dispose();
    _reference.dispose();
    _partAmount.dispose();
    super.dispose();
  }

  int? _parseMoney(String text) {
    final value = double.tryParse(
      text.replaceAll(RegExp(r'[^0-9.,]'), '').replaceAll(',', '.'),
    );
    return value == null ? null : (value * 100).round();
  }

  int _paidSoFar() => _parts.fold(0, (sum, p) => sum + p.amountCents);

  /// Amount the current tender is for: the rest of the bill, or the part
  /// typed while splitting.
  int _currentAmount(int total) {
    final remaining = total - _paidSoFar();
    if (!_splitting) return remaining;
    final typed = _parseMoney(_partAmount.text);
    return typed == null || typed <= 0 || typed > remaining ? remaining : typed;
  }

  PaymentEntry _entryFor(PaymentOption option, int amount) {
    final tendered = option.method == PaymentMethod.cash
        ? _parseMoney(_tendered.text)
        : null;
    final online = option.method == PaymentMethod.online
        ? ref.read(billChannelProvider)
        : null;
    return PaymentEntry(
      method: option.method,
      amountCents: amount,
      optionName: online?.channel.name ?? option.name,
      reference: online != null
          ? online.externalOrderId
          : (option.method == PaymentMethod.cash ? null : _reference.text),
      tenderedCents: tendered != null && tendered >= amount ? tendered : null,
    );
  }

  /// What the bill is paid with; null while something is still owed.
  List<PaymentEntry>? _payments(PaymentOption option, int total) {
    if (_splitting || _parts.isNotEmpty) {
      return _paidSoFar() == total && _parts.isNotEmpty ? [..._parts] : null;
    }
    return [_entryFor(option, total)];
  }

  void _addPart(PaymentOption option, int total) {
    final amount = _currentAmount(total);
    if (amount <= 0) return;
    setState(() {
      _parts.add(_entryFor(option, amount));
      _tendered.clear();
      _reference.clear();
      _partAmount.clear();
    });
  }

  String formatMoney(WidgetRef ref, int cents) {
    final currency = ref.watch(currencyProvider);

    return CurrencyFormatter.formatCents(cents, currency: currency);
  }

  PaymentOption? _selectedOption(List<PaymentOption> options) {
    for (final option in options) {
      if (option.id == _selectedOptionId) return option;
    }
    return options.firstOrNull;
  }

  Future<void> _pay(PaymentOption option) async {
    final payments = _payments(option, ref.read(billTotalsProvider).totalCents);
    if (payments == null) return;
    await ref
        .read(checkoutViewModelProvider.notifier)
        .completeSale(ref, option.method, payments: payments);

    if (!mounted) {
      return;
    }

    final checkoutState = ref.read(checkoutViewModelProvider);

    if (checkoutState.isCompleted) {
      ref.read(checkoutViewModelProvider.notifier).reset();
      context.go('/pos');
    }
  }

  /// Saves the sale, shows the receipt to print, then finishes exactly like
  /// [_pay] (clears the cart and returns to the PoS). The sale saved here is
  /// reused by [_pay], so no duplicate invoice is recorded.
  Future<void> _printReceipt(PaymentOption option) async {
    final cart = ref.read(cartProvider);
    final Sale sale;
    try {
      final payments = _payments(
        option,
        ref.read(billTotalsProvider).totalCents,
      );
      if (payments == null) return;
      sale = await ref
          .read(checkoutViewModelProvider.notifier)
          .recordSale(cart, option.method, payments: payments);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to save the sale: $error')),
      );
      return;
    }
    final currency = ref.read(currencyProvider);
    final template = ref.read(receiptTemplateProvider);
    final details = await ref.read(receiptBusinessDetailsProvider.future);
    final logo = await ref.read(receiptLogoProvider.future);

    if (!mounted) return;
    await showReceiptPrintDialog(
      context,
      paperSize: ref.read(receiptPaperSizeProvider),
      sale: sale,
      currency: currency,
      template: template,
      businessDetails: details,
      logo: logo,
    );

    if (!mounted) return;
    await _pay(option);
  }

  Widget _tenderSection(BuildContext context, PaymentOption option, int total) {
    final theme = Theme.of(context);
    final remaining = total - _paidSoFar();
    final amount = _currentAmount(total);
    final tendered = _parseMoney(_tendered.text);
    final needsMore = remaining > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_parts.isNotEmpty) ...[
          for (final (index, part) in _parts.indexed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check_circle_outline),
              title: Text(
                '${part.optionName ?? part.method.label} · '
                '${formatMoney(ref, part.amountCents)}',
              ),
              subtitle: part.reference?.trim().isNotEmpty == true
                  ? Text('Ref ${part.reference!.trim()}')
                  : part.changeCents > 0
                  ? Text('Change ${formatMoney(ref, part.changeCents)}')
                  : null,
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _parts.removeAt(index)),
              ),
            ),
          Text(
            needsMore
                ? 'Still to pay: ${formatMoney(ref, remaining)}'
                : 'Fully paid',
            key: const Key('remainingToPay'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
        ],
        if (needsMore) ...[
          if (_splitting) ...[
            TextField(
              key: const Key('partAmountField'),
              controller: _partAmount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Amount paid by ${option.name}',
                hintText: (remaining / 100).toStringAsFixed(2),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
          ],
          if (option.method == PaymentMethod.cash)
            TextField(
              key: const Key('cashReceivedField'),
              controller: _tendered,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Cash received (optional)',
                helperText: tendered == null
                    ? null
                    : tendered < amount
                    ? 'Less than ${formatMoney(ref, amount)}'
                    : 'Change: ${formatMoney(ref, tendered - amount)}',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            )
          else ...[
            if (option.hasUpiQr)
              UpiQrCard(
                upiId: option.upiId,
                payeeName: ref.watch(appSettingsProvider).business.displayName,
                amountCents: amount,
                amountLabel: formatMoney(ref, amount),
              ),
            TextField(
              key: const Key('paymentReferenceField'),
              controller: _reference,
              decoration: InputDecoration(
                labelText: option.method == PaymentMethod.upi
                    ? 'UPI reference / UTR (optional)'
                    : 'Approval code or last 4 digits (optional)',
                helperText: 'Helps match the bank statement later.',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (_splitting)
            FilledButton.tonalIcon(
              key: const Key('addPartPaymentButton'),
              onPressed: () => _addPart(option, total),
              icon: const Icon(Icons.add),
              label: Text('Add ${formatMoney(ref, amount)} by ${option.name}'),
            )
          else
            TextButton.icon(
              key: const Key('splitBillButton'),
              onPressed: () => setState(() => _splitting = true),
              icon: const Icon(Icons.call_split),
              label: const Text('Split the bill between payment options'),
            ),
          if (_splitting && _parts.isEmpty)
            TextButton(
              onPressed: () => setState(() {
                _splitting = false;
                _partAmount.clear();
              }),
              child: const Text('Pay in one go'),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    ref.watch(defaultTaxRateProvider);
    final totals = ref.watch(billTotalsProvider);
    final gstEnabled = ref.watch(appSettingsProvider).gst.enabled;
    final checkoutState = ref.watch(checkoutViewModelProvider);
    // Online orders are paid by their app (later, less its commission).
    final online = ref.watch(billChannelProvider);
    final paymentOptions = online == null
        ? ref.watch(paymentOptionsProvider)
        : [
            PaymentOption(
              id: 'online',
              name:
                  'Paid through ${online.channel.name}'
                  '${online.externalOrderId == null ? '' : ' (order ${online.externalOrderId})'}',
              method: PaymentMethod.online,
            ),
          ];
    final selectedOption = _selectedOption(paymentOptions);
    final checkoutDateTime = DateFormat('dd MMM yyyy, HH:mm')
        .format(DateTime.now());

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Checkout'),
      ),
      body: SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Order summary',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Text('Date and time: $checkoutDateTime'),
                          const Divider(height: 24),
                          if (cart.isEmpty)
                            const Text('No items in cart')
                          else
                            ...cart.map(
                              (item) => Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.product.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item.quantity} x ${formatMoney(ref, item.product.priceCents)}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ),
                                        Text(formatMoney(ref, item.totalCents)),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const Divider(height: 16),
                          _CheckoutAmountRow(
                            label: 'Subtotal',
                            amount: formatMoney(ref, totals.subtotalCents),
                          ),
                          const SizedBox(height: 8),
                          if (totals.gst case final gst?) ...[
                            if (gst.interState)
                              _CheckoutAmountRow(
                                label: 'IGST',
                                amount: formatMoney(ref, gst.igstCents),
                              )
                            else ...[
                              _CheckoutAmountRow(
                                label: 'CGST',
                                amount: formatMoney(ref, gst.cgstCents),
                              ),
                              const SizedBox(height: 8),
                              _CheckoutAmountRow(
                                label: 'SGST',
                                amount: formatMoney(ref, gst.sgstCents),
                              ),
                            ],
                            if (gst.cessCents > 0) ...[
                              const SizedBox(height: 8),
                              _CheckoutAmountRow(
                                label: 'Cess',
                                amount: formatMoney(ref, gst.cessCents),
                              ),
                            ],
                            if (gst.roundOffCents != 0) ...[
                              const SizedBox(height: 8),
                              _CheckoutAmountRow(
                                label: 'Round off',
                                amount: formatMoney(ref, gst.roundOffCents),
                              ),
                            ],
                          ] else
                            _CheckoutAmountRow(
                              label: 'Tax',
                              amount: formatMoney(ref, totals.taxCents),
                            ),
                          if (gstEnabled) ...[
                            const SizedBox(height: 12),
                            const BuyerGstinField(),
                          ],
                          const Divider(height: 24),
                          _CheckoutAmountRow(
                            label: 'Total',
                            amount: formatMoney(ref, totals.totalCents),
                            emphasized: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Payment option',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (paymentOptions.isEmpty)
                    const Text(
                      'No payment options configured. Add one in Settings.',
                    ),
                  for (final option in paymentOptions)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        selected: option.id == selectedOption?.id,
                        leading: Icon(
                          option.id == selectedOption?.id
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                        ),
                        title: Text(option.name),
                        onTap: () =>
                            setState(() => _selectedOptionId = option.id),
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (selectedOption != null &&
                      cart.isNotEmpty &&
                      selectedOption.method != PaymentMethod.online)
                    _tenderSection(context, selectedOption, totals.totalCents),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed:
                        cart.isEmpty ||
                            checkoutState.isSaving ||
                            selectedOption == null ||
                            _payments(selectedOption, totals.totalCents) == null
                        ? null
                        : () => _pay(selectedOption),
                    icon: checkoutState.isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.payments_outlined),
                    label: const Text('Pay without receipt'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed:
                        cart.isEmpty ||
                            checkoutState.isSaving ||
                            selectedOption == null ||
                            _payments(selectedOption, totals.totalCents) == null
                        ? null
                        : () => _printReceipt(selectedOption),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('Pay and print receipt'),
                  ),
                  if (checkoutState.errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      checkoutState.errorMessage!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckoutAmountRow extends StatelessWidget {
  const _CheckoutAmountRow({
    required this.label,
    required this.amount,
    this.emphasized = false,
  });

  final String label;
  final String amount;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final style = emphasized
        ? Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.bold)
        : Theme.of(context).textTheme.bodyMedium;

    return Row(
      children: [
        Expanded(child: Text(label, style: style)),
        Text(amount, style: style),
      ],
    );
  }
}
