/// Indian GST: shop settings, GSTIN checks, state codes, financial-year
/// numbering and the per-line tax calculation used at checkout.
///
/// Amounts are in paise (cents); rates are in basis points (1800 = 18%), so
/// fractional rates such as 0.25% and 3% fit.
library;

/// How the shop is registered under GST.
enum GstRegistration {
  /// Charges GST and issues tax invoices.
  regular,

  /// Composition scheme: may not collect tax; issues a bill of supply.
  composition;

  static GstRegistration parse(String? value) =>
      value == composition.name ? composition : regular;
}

/// GST settings, edited in Settings → Tax. When [enabled] is false the app
/// keeps its original single-rate tax behaviour.
class GstSettings {
  const GstSettings({
    this.enabled = false,
    this.gstin = '',
    this.legalName = '',
    this.stateCode = '',
    this.registration = GstRegistration.regular,
    this.invoicePrefix = '',
    this.roundOff = true,
    this.defaultRateBp = 500,
    this.pricesIncludeTax = true,
  });

  final bool enabled;
  final String gstin;
  final String legalName;

  /// Two-digit state code of the shop (taken from the GSTIN when set).
  final String stateCode;
  final GstRegistration registration;

  /// Up to 4 letters/digits before the financial year in invoice numbers.
  final String invoicePrefix;

  /// Round the bill total to the nearest rupee.
  final bool roundOff;

  /// Rate given to new products.
  final int defaultRateBp;

  /// Whether new products' prices include GST.
  final bool pricesIncludeTax;

  static const keyEnabled = 'gst.enabled';
  static const keyGstin = 'gst.gstin';
  static const keyLegalName = 'gst.legal_name';
  static const keyStateCode = 'gst.state_code';
  static const keyRegistration = 'gst.registration';
  static const keyInvoicePrefix = 'gst.invoice_prefix';
  static const keyRoundOff = 'gst.round_off';
  static const keyDefaultRate = 'gst.default_rate_bp';
  static const keyPricesIncludeTax = 'gst.prices_include_tax';

  static const allKeys = [
    keyEnabled,
    keyGstin,
    keyLegalName,
    keyStateCode,
    keyRegistration,
    keyInvoicePrefix,
    keyRoundOff,
    keyDefaultRate,
    keyPricesIncludeTax,
  ];

  bool get isComposition => registration == GstRegistration.composition;

  /// The shop's state: from the GSTIN when valid, else [stateCode].
  String get effectiveStateCode =>
      Gstin.isValid(gstin) ? gstin.substring(0, 2) : stateCode;

  GstSettings copyWith({
    bool? enabled,
    String? gstin,
    String? legalName,
    String? stateCode,
    GstRegistration? registration,
    String? invoicePrefix,
    bool? roundOff,
    int? defaultRateBp,
    bool? pricesIncludeTax,
  }) {
    return GstSettings(
      enabled: enabled ?? this.enabled,
      gstin: gstin ?? this.gstin,
      legalName: legalName ?? this.legalName,
      stateCode: stateCode ?? this.stateCode,
      registration: registration ?? this.registration,
      invoicePrefix: invoicePrefix ?? this.invoicePrefix,
      roundOff: roundOff ?? this.roundOff,
      defaultRateBp: defaultRateBp ?? this.defaultRateBp,
      pricesIncludeTax: pricesIncludeTax ?? this.pricesIncludeTax,
    );
  }

  Map<String, String> toStore() => {
    keyEnabled: '$enabled',
    keyGstin: gstin,
    keyLegalName: legalName,
    keyStateCode: stateCode,
    keyRegistration: registration.name,
    keyInvoicePrefix: invoicePrefix,
    keyRoundOff: '$roundOff',
    keyDefaultRate: '$defaultRateBp',
    keyPricesIncludeTax: '$pricesIncludeTax',
  };

  static GstSettings fromStore(Map<String, String> stored) {
    const d = GstSettings();
    final rate = int.tryParse(stored[keyDefaultRate] ?? '');
    return GstSettings(
      enabled: stored[keyEnabled] == 'true',
      gstin: (stored[keyGstin] ?? '').trim().toUpperCase(),
      legalName: stored[keyLegalName] ?? '',
      stateCode: stored[keyStateCode] ?? '',
      registration: GstRegistration.parse(stored[keyRegistration]),
      invoicePrefix: InvoicePrefix.clean(stored[keyInvoicePrefix] ?? ''),
      roundOff: stored[keyRoundOff] != 'false',
      defaultRateBp: rate != null && rate >= 0 && rate <= 10000
          ? rate
          : d.defaultRateBp,
      pricesIncludeTax: stored[keyPricesIncludeTax] != 'false',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GstSettings &&
      other.toStore().toString() == toStore().toString();

  @override
  int get hashCode => toStore().toString().hashCode;
}

/// GST slab rates offered in pickers, in basis points.
const gstRateChoicesBp = [0, 25, 300, 500, 1200, 1800, 2800, 4000];

/// `1800` → `18%`, `25` → `0.25%`.
String formatRateBp(int bp) {
  if (bp % 100 == 0) return '${bp ~/ 100}%';
  final text = (bp / 100).toStringAsFixed(2);
  return '${text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}%';
}

/// Parses `18`, `18%`, `0.25` into basis points; null when invalid.
int? parseRateBp(String text) {
  final value = double.tryParse(text.replaceAll('%', '').trim());
  if (value == null || value < 0 || value > 100) return null;
  return (value * 100).round();
}

abstract final class Gstin {
  static const _chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static final _shape = RegExp(r'^[0-9]{2}[A-Z0-9]{10}[0-9A-Z]Z[0-9A-Z]$');

  /// Standard GSTIN check digit for the first 14 characters.
  static String checkDigit(String first14) {
    var sum = 0;
    for (var i = 0; i < 14; i++) {
      final value = _chars.indexOf(first14[i]);
      final product = value * (i.isEven ? 1 : 2);
      sum += product ~/ 36 + product % 36;
    }
    return _chars[(36 - sum % 36) % 36];
  }

  static bool isValid(String? gstin) {
    final value = (gstin ?? '').trim().toUpperCase();
    if (!_shape.hasMatch(value)) return false;
    if (!gstStates.containsKey(value.substring(0, 2))) return false;
    return checkDigit(value.substring(0, 14)) == value[14];
  }

  /// Null when valid, otherwise a short reason for the user.
  static String? problem(String? gstin) {
    final value = (gstin ?? '').trim().toUpperCase();
    if (value.isEmpty) return null;
    if (value.length != 15) return 'A GSTIN has 15 characters.';
    if (!_shape.hasMatch(value)) return 'This does not look like a GSTIN.';
    if (!gstStates.containsKey(value.substring(0, 2))) {
      return 'Unknown state code ${value.substring(0, 2)}.';
    }
    if (checkDigit(value.substring(0, 14)) != value[14]) {
      return 'The last character (check digit) does not match.';
    }
    return null;
  }
}

/// GST state / union territory codes.
const gstStates = <String, String>{
  '01': 'Jammu and Kashmir',
  '02': 'Himachal Pradesh',
  '03': 'Punjab',
  '04': 'Chandigarh',
  '05': 'Uttarakhand',
  '06': 'Haryana',
  '07': 'Delhi',
  '08': 'Rajasthan',
  '09': 'Uttar Pradesh',
  '10': 'Bihar',
  '11': 'Sikkim',
  '12': 'Arunachal Pradesh',
  '13': 'Nagaland',
  '14': 'Manipur',
  '15': 'Mizoram',
  '16': 'Tripura',
  '17': 'Meghalaya',
  '18': 'Assam',
  '19': 'West Bengal',
  '20': 'Jharkhand',
  '21': 'Odisha',
  '22': 'Chhattisgarh',
  '23': 'Madhya Pradesh',
  '24': 'Gujarat',
  '26': 'Dadra and Nagar Haveli and Daman and Diu',
  '27': 'Maharashtra',
  '29': 'Karnataka',
  '30': 'Goa',
  '31': 'Lakshadweep',
  '32': 'Kerala',
  '33': 'Tamil Nadu',
  '34': 'Puducherry',
  '35': 'Andaman and Nicobar Islands',
  '36': 'Telangana',
  '37': 'Andhra Pradesh',
  '38': 'Ladakh',
  '97': 'Other Territory',
};

/// `KP` style invoice prefix: up to 4 letters/digits.
abstract final class InvoicePrefix {
  static const maxLength = 4;

  static String clean(String text) {
    final letters = text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return letters.length > maxLength
        ? letters.substring(0, maxLength)
        : letters;
  }
}

/// GST financial year (April to March), written `2627` for 2026-27.
abstract final class GstFinancialYear {
  static int startYear(DateTime date) =>
      date.month >= 4 ? date.year : date.year - 1;

  static String code(DateTime date) {
    final start = startYear(date);
    final a = (start % 100).toString().padLeft(2, '0');
    final b = ((start + 1) % 100).toString().padLeft(2, '0');
    return '$a$b';
  }

  /// `2026-27`.
  static String label(DateTime date) {
    final start = startYear(date);
    return '$start-${((start + 1) % 100).toString().padLeft(2, '0')}';
  }

  /// Invoice number prefix for [date] before the counter, e.g. `KP2627-`.
  static String invoicePrefix(String shopPrefix, DateTime date) =>
      '$shopPrefix${code(date)}-';

  /// Credit note prefix, e.g. `CN2627-`.
  static String creditNotePrefix(DateTime date) => 'CN${code(date)}-';
}

/// One cart line going into the GST calculation.
class GstLineInput {
  const GstLineInput({
    required this.unitPriceCents,
    required this.quantity,
    required this.rateBp,
    this.cessBp = 0,
    this.priceIncludesTax = true,
  });

  final int unitPriceCents;
  final int quantity;
  final int rateBp;
  final int cessBp;
  final bool priceIncludesTax;
}

class GstLine {
  const GstLine({
    required this.rateBp,
    required this.taxableCents,
    this.cgstCents = 0,
    this.sgstCents = 0,
    this.igstCents = 0,
    this.cessCents = 0,
  });

  final int rateBp;
  final int taxableCents;
  final int cgstCents;
  final int sgstCents;
  final int igstCents;
  final int cessCents;

  int get taxCents => cgstCents + sgstCents + igstCents + cessCents;
  int get grossCents => taxableCents + taxCents;
}

/// Tax summary for one rate, as printed on the invoice and used in GSTR-1.
class GstRateSummary {
  const GstRateSummary({
    required this.rateBp,
    required this.taxableCents,
    required this.cgstCents,
    required this.sgstCents,
    required this.igstCents,
    required this.cessCents,
  });

  final int rateBp;
  final int taxableCents;
  final int cgstCents;
  final int sgstCents;
  final int igstCents;
  final int cessCents;

  int get taxCents => cgstCents + sgstCents + igstCents + cessCents;
}

class GstBill {
  const GstBill({
    required this.lines,
    required this.interState,
    required this.roundOffCents,
  });

  final List<GstLine> lines;
  final bool interState;
  final int roundOffCents;

  int get taxableCents => lines.fold(0, (s, l) => s + l.taxableCents);
  int get cgstCents => lines.fold(0, (s, l) => s + l.cgstCents);
  int get sgstCents => lines.fold(0, (s, l) => s + l.sgstCents);
  int get igstCents => lines.fold(0, (s, l) => s + l.igstCents);
  int get cessCents => lines.fold(0, (s, l) => s + l.cessCents);
  int get taxCents => lines.fold(0, (s, l) => s + l.taxCents);
  int get totalCents => taxableCents + taxCents + roundOffCents;

  List<GstRateSummary> get byRate => summarise(lines);

  static List<GstRateSummary> summarise(Iterable<GstLine> lines) {
    final groups = <int, List<GstLine>>{};
    for (final line in lines) {
      groups.putIfAbsent(line.rateBp, () => []).add(line);
    }
    final rates = groups.keys.toList()..sort();
    return [
      for (final rate in rates)
        GstRateSummary(
          rateBp: rate,
          taxableCents: groups[rate]!.fold(0, (s, l) => s + l.taxableCents),
          cgstCents: groups[rate]!.fold(0, (s, l) => s + l.cgstCents),
          sgstCents: groups[rate]!.fold(0, (s, l) => s + l.sgstCents),
          igstCents: groups[rate]!.fold(0, (s, l) => s + l.igstCents),
          cessCents: groups[rate]!.fold(0, (s, l) => s + l.cessCents),
        ),
    ];
  }
}

abstract final class GstCalculator {
  static int _round(num value) => value.round();

  /// Tax for each line.
  ///
  /// * Intra-state: CGST and SGST, each half the rate, rounded separately.
  /// * Inter-state ([interState]): IGST at the full rate.
  /// * Tax-inclusive prices: the line total stays exactly what the customer
  ///   was shown; the taxable value absorbs any rounding.
  /// * [composition]: no tax at all (bill of supply).
  /// * [roundOff]: bill total rounded to the nearest rupee.
  /// * [taxPaidByOperator]: restaurant food sold through Zomato, Swiggy and
  ///   the like (section 9(5)): the app charges and pays the GST, so the
  ///   line is its price (before GST) with no tax; the rate is kept for
  ///   GSTR-1.
  static GstBill calculate(
    List<GstLineInput> inputs, {
    bool interState = false,
    bool composition = false,
    bool roundOff = true,
    bool taxPaidByOperator = false,
  }) {
    final lines = <GstLine>[];
    for (final input in inputs) {
      final amount = input.unitPriceCents * input.quantity;
      if (composition) {
        lines.add(GstLine(rateBp: 0, taxableCents: amount));
        continue;
      }
      if (taxPaidByOperator) {
        lines.add(GstLine(rateBp: input.rateBp, taxableCents: amount));
        continue;
      }
      final rate = input.rateBp;
      final cessRate = input.cessBp;
      final base = input.priceIncludesTax
          ? _round(amount * 10000 / (10000 + rate + cessRate))
          : amount;
      final cess = _round(base * cessRate / 10000);
      int cgst = 0, sgst = 0, igst = 0;
      if (interState) {
        igst = _round(base * rate / 10000);
      } else {
        cgst = _round(base * rate / 20000);
        sgst = cgst;
      }
      final taxable = input.priceIncludesTax
          ? amount - cgst - sgst - igst - cess
          : amount;
      lines.add(
        GstLine(
          rateBp: rate,
          taxableCents: taxable,
          cgstCents: cgst,
          sgstCents: sgst,
          igstCents: igst,
          cessCents: cess,
        ),
      );
    }
    final raw = lines.fold<int>(0, (s, l) => s + l.grossCents);
    final rounded = roundOff && !taxPaidByOperator
        ? _round(raw / 100) * 100
        : raw;
    return GstBill(
      lines: lines,
      interState: interState,
      roundOffCents: rounded - raw,
    );
  }

  /// Inter-state when the buyer's GSTIN is from another state than the shop.
  static bool isInterState({
    required String shopStateCode,
    String? buyerGstin,
  }) {
    if (!Gstin.isValid(buyerGstin) || shopStateCode.isEmpty) return false;
    return buyerGstin!.trim().substring(0, 2) != shopStateCode;
  }
}
