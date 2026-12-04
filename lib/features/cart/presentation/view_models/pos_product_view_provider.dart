import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How the PoS shows the products: a list (name, stock, price, Add) or
/// tiles (pictures only, tap to add).
enum PosProductView { list, tiles }

/// The PoS product view. Always opens as tiles: a switch to the list lasts
/// until the PoS screen is left, and is not saved.
final posProductViewProvider =
    NotifierProvider.autoDispose<PosProductViewNotifier, PosProductView>(
      PosProductViewNotifier.new,
    );

class PosProductViewNotifier extends Notifier<PosProductView> {
  @override
  PosProductView build() => PosProductView.tiles;

  void set(PosProductView view) => state = view;
}
