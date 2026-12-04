import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/currency/currency_formatter.dart';
import '../../../../core/currency/currency_provider.dart';
import '../../../cart/presentation/view_models/cart_view_model.dart';
import '../../data/models/product.dart';

/// PoS tile view: the product's picture only; tap to add it to the cart.
/// Hover or long-press shows the name and price. A product without a
/// picture shows its name instead, so it can still be found. The count
/// already in the cart sits in the corner; out of stock tiles are greyed.
class ProductImageTile extends ConsumerWidget {
  const ProductImageTile({
    super.key,
    required this.product,
    this.onAddedToCart,
  });

  final Product product;

  /// Called after a tap puts the product in the cart.
  final VoidCallback? onAddedToCart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final inCart = ref.watch(
      cartProvider.select((items) {
        for (final item in items) {
          if (item.product.id == product.id) return item.quantity;
        }
        return 0;
      }),
    );
    final isOutOfStock = product.stockQuantity - inCart <= 0;
    final price = CurrencyFormatter.formatCents(
      product.priceCents,
      currency: ref.watch(currencyProvider),
    );
    final imagePath = product.imagePath;
    final hasImage = imagePath != null && imagePath.isNotEmpty;

    Widget nameInstead() => Center(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          product.name,
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );

    Widget picture = hasImage
        ? Image.file(
            File(imagePath),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => nameInstead(),
          )
        : nameInstead();
    if (isOutOfStock) {
      picture = ColorFiltered(
        colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation),
        child: Opacity(opacity: 0.5, child: picture),
      );
    }

    return Tooltip(
      message: isOutOfStock
          ? '${product.name} · $price · Out of stock'
          : '${product.name} · $price',
      child: Card(
        key: Key('posProductTile-${product.id}'),
        margin: const EdgeInsets.all(4),
        clipBehavior: Clip.antiAlias,
        color: colorScheme.surfaceContainerHighest,
        child: Stack(
          fit: StackFit.expand,
          children: [
            picture,
            if (inCart > 0)
              Positioned(
                top: 4,
                right: 4,
                child: Badge.count(
                  count: inCart,
                  backgroundColor: colorScheme.primary,
                  textColor: colorScheme.onPrimary,
                ),
              ),
            // On top, so the tap ripple shows over the picture.
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: isOutOfStock
                    ? null
                    : () {
                        ref.read(cartProvider.notifier).addProduct(product);
                        onAddedToCart?.call();
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
