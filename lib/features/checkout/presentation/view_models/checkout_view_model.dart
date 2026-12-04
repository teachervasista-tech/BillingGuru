import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/database_provider.dart';
import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/tax/gst.dart';
import '../../../../core/tax/tax_rate_provider.dart';
import '../../../cart/domain/bill_totals.dart';
import '../../../cart/presentation/view_models/bill_totals_provider.dart';
import '../../../cart/domain/cart_item.dart';
import '../../../cart/presentation/view_models/cart_view_model.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../customers/presentation/customer_providers.dart';
import '../../../orders/presentation/order_providers.dart';
import '../../../sales/presentation/view_models/sales_view_model.dart';
import '../../../dashboard/presentation/view_models/dashboard_view_model.dart';
import '../../../reports/presentation/providers/report_providers.dart';
import '../../data/repositories/checkout_repository.dart';
import '../../domain/invoice_sequence.dart';
import '../../domain/payment.dart';
import '../../domain/sale.dart';
import '../../domain/sale_item.dart';
import '../../domain/sale_payment.dart';

final checkoutRepositoryProvider = Provider<CheckoutRepository>((ref) {
  return CheckoutRepository(database: ref.watch(appDatabaseProvider));
});

final checkoutViewModelProvider =
    NotifierProvider<CheckoutViewModel, CheckoutState>(CheckoutViewModel.new);

class CheckoutState {
  const CheckoutState({
    this.isSaving = false,
    this.isCompleted = false,
    this.errorMessage,
    this.lastSale,
  });

  final bool isSaving;
  final bool isCompleted;
  final String? errorMessage;
  final Sale? lastSale;

  CheckoutState copyWith({
    bool? isSaving,
    bool? isCompleted,
    String? errorMessage,
    Sale? lastSale,
    bool clearError = false,
  }) {
    return CheckoutState(
      isSaving: isSaving ?? this.isSaving,
      isCompleted: isCompleted ?? this.isCompleted,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
      lastSale: lastSale ?? this.lastSale,
    );
  }
}

class CheckoutViewModel extends Notifier<CheckoutState> {
  static const Uuid _uuid = Uuid();

  // The sale already saved for the current cart, so printing or paying again
  // for the same cart never records a duplicate invoice.
  Sale? _recordedSale;
  String? _recordedCartSignature;

  @override
  CheckoutState build() {
    ref.listen(cartProvider, (_, cart) {
      if (cart.isEmpty) {
        _recordedSale = null;
        _recordedCartSignature = null;
      }
    });
    return const CheckoutState();
  }

  String _cartSignature(List<CartItem> cart) {
    final items = cart
        .map(
          (item) =>
              '${item.product.id}:${item.quantity}:${item.product.priceCents}',
        )
        .join('|');
    return '$items#${ref.read(selectedCustomerProvider)?.id ?? ''}'
        '#${ref.read(buyerGstinProvider) ?? ''}'
        '#${ref.read(billChannelProvider)?.channel.id ?? ''}';
  }

  /// Saves the cart as a sale the first time it is called for a given cart
  /// and returns the same sale on later calls.
  Future<Sale> recordSale(
    List<CartItem> cart,
    PaymentMethod paymentMethod, {
    List<PaymentEntry>? payments,
  }) async {
    final signature = _cartSignature(cart);
    final existing = _recordedSale;
    if (existing != null && _recordedCartSignature == signature) {
      return existing;
    }

    final sale = await buildSale(cart, paymentMethod, payments: payments);
    await ref.read(checkoutRepositoryProvider).saveSale(sale);
    _recordedSale = sale;
    _recordedCartSignature = signature;

    // A restaurant order billed: close it, and send the kitchen anything it
    // has not had yet.
    await ref.read(activeOrderProvider.notifier).billed(cart, sale.id);

    ref.invalidate(dashboardViewModelProvider);
    ref.invalidate(salesViewModelProvider);
    ref.invalidate(reportProvider);
    ref.invalidate(customerStatsProvider);
    ref.invalidate(customerSalesProvider);
    return sale;
  }

  Future<void> completeCashSale(WidgetRef ref) async {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) {
      state = state.copyWith(errorMessage: 'The cart is empty.');
      return;
    }

    await _completeSale(
      ref: ref,
      cart: cart,
      paymentMethod: PaymentMethod.cash,
    );
  }

  Future<void> completeCardSale(WidgetRef ref) async {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) {
      state = state.copyWith(errorMessage: 'The cart is empty.');
      return;
    }

    await _completeSale(
      ref: ref,
      cart: cart,
      paymentMethod: PaymentMethod.card,
    );
  }

  Future<void> completeSale(
    WidgetRef ref,
    PaymentMethod paymentMethod, {
    List<PaymentEntry>? payments,
  }) async {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) {
      state = state.copyWith(errorMessage: 'The cart is empty.');
      return;
    }

    await _completeSale(
      ref: ref,
      cart: cart,
      paymentMethod: paymentMethod,
      payments: payments,
    );
  }

  /// [payments] must add up to the bill total; without them the whole bill
  /// is paid by [paymentMethod].
  Future<Sale> buildSale(
    List<CartItem> cart,
    PaymentMethod paymentMethod, {
    List<PaymentEntry>? payments,
  }) async {
    final now = DateTime.now();
    final gstSettings = ref.read(appSettingsProvider).gst;
    final repository = ref.read(checkoutRepositoryProvider);
    final invoiceNumber = gstSettings.enabled
        ? await repository.nextGstInvoiceNumber(gstSettings.invoicePrefix, now)
        : await repository.nextInvoiceNumber(
            await ref.read(invoiceSequenceResetProvider.future),
            now,
          );
    final saleId = _uuid.v4();
    final buyerGstin = ref.read(buyerGstinProvider);
    final customer = ref.read(selectedCustomerProvider);
    final online = ref.read(billChannelProvider);
    final totals = BillTotals.of(
      cart,
      gst: gstSettings,
      legacyRatePercent: ref.read(defaultTaxRateProvider),
      buyerGstin: buyerGstin,
      taxPaidByOperator: online?.channel.ecoPaysGst ?? false,
    );
    final gstLines = totals.gst?.lines;

    final entries =
        payments ??
        [
          if (online != null)
            // The app pays the shop later, less its commission.
            PaymentEntry(
              method: PaymentMethod.online,
              amountCents: totals.totalCents,
              optionName: online.channel.name,
              reference: online.externalOrderId,
            )
          else
            PaymentEntry(method: paymentMethod, amountCents: totals.totalCents),
        ];
    final paid = entries.fold<int>(0, (sum, e) => sum + e.amountCents);
    if (paid != totals.totalCents) {
      throw StateError('The payments do not add up to the bill total.');
    }
    final salePayments = [
      for (final entry in entries)
        SalePayment(
          id: _uuid.v4(),
          saleId: saleId,
          method: entry.method,
          amountCents: entry.amountCents,
          optionName: entry.optionName,
          reference: (entry.reference?.trim().isEmpty ?? true)
              ? null
              : entry.reference!.trim(),
          tenderedCents: entry.tenderedCents,
          changeCents: entry.changeCents,
        ),
    ];

    final saleItems = [
      for (final (index, cartItem) in cart.indexed)
        SaleItem(
          id: _uuid.v4(),
          saleId: saleId,
          productId: cartItem.product.id,
          productName: cartItem.product.name,
          quantity: cartItem.quantity,
          unitPriceCents: cartItem.product.priceCents,
          unitCostCents: cartItem.product.costPriceCents,
          totalCents: cartItem.totalCents,
          hsnSac: gstLines == null
              ? null
              : (cartItem.product.hsnSac.trim().isEmpty
                    ? null
                    : cartItem.product.hsnSac.trim()),
          gstRateBp: gstLines?[index].rateBp,
          taxableCents: gstLines?[index].taxableCents,
          cgstCents: gstLines?[index].cgstCents ?? 0,
          sgstCents: gstLines?[index].sgstCents ?? 0,
          igstCents: gstLines?[index].igstCents ?? 0,
          cessCents: gstLines?[index].cessCents ?? 0,
        ),
    ];

    return Sale(
      id: saleId,
      invoiceNumber: invoiceNumber,
      items: saleItems,
      subtotalCents: totals.subtotalCents,
      discountCents: 0,
      taxCents: totals.taxCents,
      totalCents: totals.totalCents,
      paymentMethod: entries.length == 1
          ? entries.single.method
          : paymentMethod,
      payments: salePayments,
      channel: online,
      createdAt: now,
      syncStatus: 'pending',
      customerId: customer?.id,
      customerName: customer?.name,
      userId: ref.read(currentUserProvider)?.id,
      gst: gstSettings.enabled
          ? SaleGst(
              documentType: gstSettings.isComposition
                  ? GstDocumentType.billOfSupply
                  : GstDocumentType.taxInvoice,
              financialYear: GstFinancialYear.label(now),
              shopGstin: gstSettings.gstin.isEmpty ? null : gstSettings.gstin,
              buyerGstin: buyerGstin,
              buyerName: buyerGstin == null ? null : customer?.name,
              placeOfSupply: buyerGstin != null
                  ? buyerGstin.substring(0, 2)
                  : (gstSettings.effectiveStateCode.isEmpty
                        ? null
                        : gstSettings.effectiveStateCode),
              interState: totals.gst?.interState ?? false,
              roundOffCents: totals.roundOffCents,
            )
          : null,
    );
  }

  Future<void> _completeSale({
    required WidgetRef ref,
    required List<CartItem> cart,
    required PaymentMethod paymentMethod,
    List<PaymentEntry>? payments,
  }) async {
    state = state.copyWith(isSaving: true, clearError: true);

    try {
      final sale = await recordSale(cart, paymentMethod, payments: payments);

      ref.read(cartProvider.notifier).clear();

      state = state.copyWith(
        isSaving: false,
        isCompleted: true,
        lastSale: sale,
      );
    } catch (error) {
      state = state.copyWith(
        isSaving: false,
        errorMessage: 'Unable to save the sale: $error',
      );
    }
  }

  void reset() {
    state = const CheckoutState();
  }
}
