import '../../../core/database/row_reader.dart';

/// An online ordering app the shop sells through (Zomato, Swiggy, ...),
/// with what it keeps from each order. Rates are basis points
/// (2500 = 25%).
class SalesChannel {
  const SalesChannel({
    required this.id,
    required this.name,
    this.commissionBp = 0,
    this.feeCents = 0,
    this.feeGstBp = 1800,
    this.tdsBp = 10,
    this.tcsBp = 0,
    this.ecoGstin = '',
    this.ecoPaysGst = true,
    this.payoutDays = 7,
    this.sortOrder = 0,
    this.isActive = true,
  });

  final String id;
  final String name;

  /// Commission on the food value (before GST).
  final int commissionBp;

  /// Fixed fee per order (payment gateway, platform fee).
  final int feeCents;

  /// GST the app charges on its commission and fees (18%).
  final int feeGstBp;

  /// Income tax TDS the app deducts (section 194-O, 0.1%).
  final int tdsBp;

  /// GST TCS the app deducts (section 52). Not on restaurant food, where
  /// the app pays the GST itself.
  final int tcsBp;

  /// The app's GSTIN in the shop's state (for GSTR-1 table 14).
  final String ecoGstin;

  /// Restaurant service: the app charges and pays the 5% GST (section
  /// 9(5)), so the shop's bill carries no tax.
  final bool ecoPaysGst;

  /// How many days after an order its money is expected.
  final int payoutDays;
  final int sortOrder;
  final bool isActive;

  /// Built-in channels; their rates start at zero until the shop sets them.
  static const zomatoId = 'zomato';
  static const swiggyId = 'swiggy';

  /// What the app should pay out for an order of [foodCents] (before GST).
  PayoutEstimate estimate(int foodCents) {
    int pct(int bp, int of) => (of * bp / 10000).round();
    final commission = pct(commissionBp, foodCents);
    final feeGst = pct(feeGstBp, commission + feeCents);
    final tds = pct(tdsBp, foodCents);
    final tcs = pct(tcsBp, foodCents);
    return PayoutEstimate(
      foodCents: foodCents,
      commissionCents: commission,
      feeCents: feeCents,
      feeGstCents: feeGst,
      tdsCents: tds,
      tcsCents: tcs,
    );
  }

  Map<String, Object?> toRow() => {
    'id': id,
    'name': name,
    'commission_bp': commissionBp,
    'fee_cents': feeCents,
    'fee_gst_bp': feeGstBp,
    'tds_bp': tdsBp,
    'tcs_bp': tcsBp,
    'eco_gstin': ecoGstin.isEmpty ? null : ecoGstin,
    'eco_pays_gst': ecoPaysGst ? 1 : 0,
    'payout_days': payoutDays,
    'sort_order': sortOrder,
    'is_active': isActive ? 1 : 0,
  };

  factory SalesChannel.fromRow(Map<String, Object?> row) => SalesChannel(
    id: row.stringOf('id'),
    name: row.stringOf('name'),
    commissionBp: row.intOf('commission_bp'),
    feeCents: row.intOf('fee_cents'),
    feeGstBp: row.intOf('fee_gst_bp'),
    tdsBp: row.intOf('tds_bp'),
    tcsBp: row.intOf('tcs_bp'),
    ecoGstin: row.stringOf('eco_gstin'),
    ecoPaysGst: row.intOf('eco_pays_gst') == 1,
    payoutDays: row.intOf('payout_days'),
    sortOrder: row.intOf('sort_order'),
    isActive: row.intOf('is_active') == 1,
  );

  SalesChannel copyWith({
    String? name,
    int? commissionBp,
    int? feeCents,
    int? feeGstBp,
    int? tdsBp,
    int? tcsBp,
    String? ecoGstin,
    bool? ecoPaysGst,
    int? payoutDays,
    bool? isActive,
  }) => SalesChannel(
    id: id,
    name: name ?? this.name,
    commissionBp: commissionBp ?? this.commissionBp,
    feeCents: feeCents ?? this.feeCents,
    feeGstBp: feeGstBp ?? this.feeGstBp,
    tdsBp: tdsBp ?? this.tdsBp,
    tcsBp: tcsBp ?? this.tcsBp,
    ecoGstin: ecoGstin ?? this.ecoGstin,
    ecoPaysGst: ecoPaysGst ?? this.ecoPaysGst,
    payoutDays: payoutDays ?? this.payoutDays,
    sortOrder: sortOrder,
    isActive: isActive ?? this.isActive,
  );
}

class PayoutEstimate {
  const PayoutEstimate({
    required this.foodCents,
    required this.commissionCents,
    required this.feeCents,
    required this.feeGstCents,
    required this.tdsCents,
    required this.tcsCents,
  });

  final int foodCents;
  final int commissionCents;
  final int feeCents;
  final int feeGstCents;
  final int tdsCents;
  final int tcsCents;

  int get deductionsCents =>
      commissionCents + feeCents + feeGstCents + tdsCents + tcsCents;
  int get netCents => foodCents - deductionsCents;
}

/// The online order a bill belongs to: its app, the app's order id, and
/// the prices and GST rule that apply.
class BillChannel {
  const BillChannel({
    required this.channel,
    this.externalOrderId,
    this.prices = const {},
  });

  final SalesChannel channel;
  final String? externalOrderId;

  /// Product id → price on this app, where it differs.
  final Map<String, int> prices;
}
