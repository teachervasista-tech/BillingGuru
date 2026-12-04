import '../../products/data/models/product.dart';

class CartItem {
  const CartItem({required this.product, required this.quantity, this.note});

  final Product product;
  final int quantity;

  /// Kitchen note for a restaurant order (e.g. "less spicy").
  final String? note;

  int get totalCents => product.priceCents * quantity;

  CartItem copyWith({
    Product? product,
    int? quantity,
    String? note,
    bool clearNote = false,
  }) {
    return CartItem(
      product: product ?? this.product,
      quantity: quantity ?? this.quantity,
      note: clearNote ? null : note ?? this.note,
    );
  }
}
