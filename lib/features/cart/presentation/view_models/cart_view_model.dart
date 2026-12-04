import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../channels/domain/sales_channel.dart';
import '../../../products/data/models/product.dart';
import '../../domain/cart_item.dart';

/// The ordering app the current bill is for (an online order), or null.
/// Set by the active restaurant order.
final billChannelProvider = NotifierProvider<BillChannelNotifier, BillChannel?>(
  BillChannelNotifier.new,
);

class BillChannelNotifier extends Notifier<BillChannel?> {
  @override
  BillChannel? build() => null;

  void set(BillChannel? channel) => state = channel;
}

final cartProvider = NotifierProvider<CartViewModel, List<CartItem>>(
  CartViewModel.new,
);

class CartViewModel extends Notifier<List<CartItem>> {
  @override
  List<CartItem> build() {
    return const [];
  }

  void addProduct(Product product) {
    // Online orders: the dish's price on that app.
    final appPrice = ref.read(billChannelProvider)?.prices[product.id];
    if (appPrice != null) product = product.copyWith(priceCents: appPrice);
    final existingIndex = state.indexWhere(
      (item) => item.product.id == product.id,
    );

    if (existingIndex == -1) {
      state = [...state, CartItem(product: product, quantity: 1)];
      return;
    }

    final items = [...state];
    final existingItem = items[existingIndex];

    if (!product.canSellMore(existingItem.quantity)) return;

    items[existingIndex] = existingItem.copyWith(
      quantity: existingItem.quantity + 1,
    );
    state = items;
  }

  void increaseQuantity(String productId) {
    final index = state.indexWhere((item) => item.product.id == productId);
    if (index == -1) return;

    final item = state[index];
    if (!item.product.canSellMore(item.quantity)) return;

    final items = [...state];
    items[index] = item.copyWith(quantity: item.quantity + 1);
    state = items;
  }

  void decreaseQuantity(String productId) {
    final index = state.indexWhere((item) => item.product.id == productId);
    if (index == -1) return;

    final item = state[index];
    if (item.quantity <= 1) {
      removeProduct(productId);
      return;
    }

    final items = [...state];
    items[index] = item.copyWith(quantity: item.quantity - 1);
    state = items;
  }

  void removeProduct(String productId) {
    state = state.where((item) => item.product.id != productId).toList();
  }

  void clear() {
    state = const [];
  }

  /// Loads a saved restaurant order into the cart.
  void replaceAll(List<CartItem> items) {
    state = List.unmodifiable(items);
  }

  void setNote(String productId, String? note) {
    final text = note?.trim() ?? '';
    state = [
      for (final item in state)
        if (item.product.id == productId)
          item.copyWith(note: text, clearNote: text.isEmpty)
        else
          item,
    ];
  }

  int get itemCount => state.fold(0, (total, item) => total + item.quantity);

  // Bill totals (subtotal, tax, total) depend on GST settings and the
  // buyer: read them from `billTotalsProvider`.
}
