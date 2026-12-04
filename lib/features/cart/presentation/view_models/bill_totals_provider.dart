import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/settings/app_settings_provider.dart';
import '../../../../core/tax/gst.dart';
import '../../../../core/tax/tax_rate_provider.dart';
import '../../../customers/presentation/customer_providers.dart';
import '../../domain/bill_totals.dart';
import 'cart_view_model.dart';

/// Buyer GSTIN typed at checkout for a B2B invoice. Null until the cashier
/// edits the field (then a valid GSTIN saved as the selected customer's tax
/// ID is used); an empty string means "no buyer GSTIN" on purpose.
final buyerGstinOverrideProvider =
    NotifierProvider<BuyerGstinOverride, String?>(BuyerGstinOverride.new);

class BuyerGstinOverride extends Notifier<String?> {
  @override
  String? build() {
    ref.listen(cartProvider, (_, cart) {
      if (cart.isEmpty) state = null;
    });
    return null;
  }

  void set(String gstin) => state = gstin.trim().toUpperCase();
}

/// Valid buyer GSTIN for the current bill, or null for a B2C bill.
final buyerGstinProvider = Provider<String?>((ref) {
  final typed = ref.watch(buyerGstinOverrideProvider);
  if (typed != null) return Gstin.isValid(typed) ? typed : null;
  final taxId = ref
      .watch(selectedCustomerProvider)
      ?.taxId
      ?.trim()
      .toUpperCase();
  return Gstin.isValid(taxId) ? taxId : null;
});

final billTotalsProvider = Provider<BillTotals>((ref) {
  return BillTotals.of(
    ref.watch(cartProvider),
    gst: ref.watch(appSettingsProvider).gst,
    legacyRatePercent: ref.watch(defaultTaxRateProvider),
    buyerGstin: ref.watch(buyerGstinProvider),
    taxPaidByOperator:
        ref.watch(billChannelProvider)?.channel.ecoPaysGst ?? false,
  );
});
