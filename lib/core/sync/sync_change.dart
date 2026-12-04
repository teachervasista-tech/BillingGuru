import 'dart:convert';

/// How a row in a [SyncChange] is written on the PC.
enum SyncRowMode {
  /// Plain INSERT; a clash is an error (the change is reported as failed).
  insert,

  /// INSERT OR IGNORE: history copied once (e.g. data made before pairing).
  insertIgnore,

  /// INSERT, or UPDATE the existing row. For `products` the stock quantity is
  /// only taken on insert: afterwards stock moves only through deltas.
  upsert,
}

class SyncRow {
  const SyncRow(this.table, this.mode, this.values);

  final String table;
  final SyncRowMode mode;
  final Map<String, Object?> values;

  Map<String, Object?> toJson() => {'t': table, 'm': mode.name, 'v': values};

  factory SyncRow.fromJson(Map<String, Object?> json) => SyncRow(
    json['t'] as String,
    SyncRowMode.values.byName(json['m'] as String),
    Map<String, Object?>.from(json['v'] as Map),
  );
}

/// `table.column += by` for the row [id] (stock, returned quantities,
/// refunded totals), so changes from several tills add up.
class SyncDelta {
  const SyncDelta(this.table, this.id, this.column, this.by);

  final String table;
  final String id;
  final String column;
  final int by;

  Map<String, Object?> toJson() => {
    't': table,
    'id': id,
    'c': column,
    'by': by,
  };

  factory SyncDelta.fromJson(Map<String, Object?> json) => SyncDelta(
    json['t'] as String,
    json['id'] as String,
    json['c'] as String,
    json['by'] as int,
  );
}

/// Sets columns on the existing row [id] (e.g. a sale's status).
class SyncSet {
  const SyncSet(this.table, this.id, this.values);

  final String table;
  final String id;
  final Map<String, Object?> values;

  Map<String, Object?> toJson() => {'t': table, 'id': id, 'v': values};

  factory SyncSet.fromJson(Map<String, Object?> json) => SyncSet(
    json['t'] as String,
    json['id'] as String,
    Map<String, Object?>.from(json['v'] as Map),
  );
}

/// One change made on the phone (a sale, a return, a product edit, a stock
/// adjustment...), sent to the PC and applied there exactly once, in a
/// single transaction.
class SyncChange {
  SyncChange({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.rows = const [],
    this.deltas = const [],
    this.sets = const [],
  });

  /// Unique id; the PC remembers it so a retried push is not applied twice.
  final String id;

  /// What happened, for the sync screen: sale, return, void, product,
  /// stock, customer.
  final String kind;
  final DateTime createdAt;
  final List<SyncRow> rows;
  final List<SyncDelta> deltas;
  final List<SyncSet> sets;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'at': createdAt.toIso8601String(),
    'rows': [for (final r in rows) r.toJson()],
    'deltas': [for (final d in deltas) d.toJson()],
    'sets': [for (final s in sets) s.toJson()],
  };

  String encode() => jsonEncode(toJson());

  factory SyncChange.fromJson(Map<String, Object?> json) => SyncChange(
    id: json['id'] as String,
    kind: json['kind'] as String,
    createdAt: DateTime.parse(json['at'] as String),
    rows: [
      for (final r in json['rows'] as List? ?? const [])
        SyncRow.fromJson(Map<String, Object?>.from(r as Map)),
    ],
    deltas: [
      for (final d in json['deltas'] as List? ?? const [])
        SyncDelta.fromJson(Map<String, Object?>.from(d as Map)),
    ],
    sets: [
      for (final s in json['sets'] as List? ?? const [])
        SyncSet.fromJson(Map<String, Object?>.from(s as Map)),
    ],
  );

  factory SyncChange.decode(String text) =>
      SyncChange.fromJson(Map<String, Object?>.from(jsonDecode(text) as Map));
}

/// What a paired phone may change on the PC. Anything else in a pushed
/// change is refused, whatever the phone sends.
abstract final class SyncWhitelist {
  static const rowTables = {
    'sales',
    'sale_items',
    'sale_payments',
    'stock_movements',
    'sale_returns',
    'sale_return_items',
    'customers',
    'expenses',
    'products',
    'shifts',
    'orders',
    'order_items',
    'kots',
    'kot_items',
  };

  /// Order rows are sent whole after every change on the phone.
  static const upsertTables = {
    'products',
    'customers',
    'orders',
    'order_items',
  };

  static const deltas = {
    'products': {'stock_quantity'},
    'sale_items': {'returned_quantity'},
    'sales': {'refunded_cents', 'refunded_tax_cents'},
  };

  static const sets = {
    'sales': {'status'},
    'kots': {'status', 'updated_at'},
    'products': {'is_active', 'cost_price_cents'},
  };

  /// Never taken from a phone: the PC decides these itself.
  static const ignoredColumns = {'sync_rev', 'device_id'};
}
