import '../../../core/database/row_reader.dart';

enum OrderType {
  dineIn('dine_in', 'Dine-in'),
  takeaway('takeaway', 'Takeaway'),
  delivery('delivery', 'Delivery'),

  /// From Zomato, Swiggy or another app.
  online('online', 'Online');

  const OrderType(this.dbValue, this.label);

  final String dbValue;
  final String label;

  static OrderType parse(String? value) =>
      values.firstWhere((t) => t.dbValue == value, orElse: () => takeaway);
}

enum OrderStatus {
  open,
  billed,
  cancelled;

  static OrderStatus parse(String? value) =>
      values.firstWhere((s) => s.name == value, orElse: () => open);
}

/// Where an online order stands with its app.
enum ChannelOrderStatus {
  /// Arrived through a connector; waiting for the cashier to accept it.
  incoming('new'),
  accepted('accepted'),
  rejected('rejected'),

  /// The app was told the food is ready.
  ready('ready');

  const ChannelOrderStatus(this.dbValue);

  final String dbValue;

  static ChannelOrderStatus? parse(String? value) {
    for (final s in values) {
      if (s.dbValue == value) return s;
    }
    return null;
  }
}

/// Kitchen ticket progress. Only moves forward, except from the kitchen
/// screen itself (recall).
enum KotStatus {
  pending('new', 'New'),
  preparing('preparing', 'Preparing'),
  ready('ready', 'Ready'),
  served('served', 'Served'),
  cancelled('cancelled', 'Cancelled');

  const KotStatus(this.dbValue, this.label);

  final String dbValue;
  final String label;

  KotStatus? get next => switch (this) {
    pending => preparing,
    preparing => ready,
    ready => served,
    _ => null,
  };

  KotStatus? get previous => switch (this) {
    preparing => pending,
    ready => preparing,
    served => ready,
    _ => null,
  };

  static KotStatus parse(String? value) =>
      values.firstWhere((s) => s.dbValue == value, orElse: () => pending);
}

class KitchenStation {
  const KitchenStation({
    required this.id,
    required this.name,
    this.printerName,
    this.sortOrder = 0,
  });

  final String id;
  final String name;

  /// Printer the station's tickets go to without asking; null = shown on
  /// the kitchen screen only.
  final String? printerName;
  final int sortOrder;

  factory KitchenStation.fromRow(Map<String, Object?> row) => KitchenStation(
    id: row.stringOf('id'),
    name: row.stringOf('name'),
    printerName: row.stringOrNull('printer_name'),
    sortOrder: row.intOf('sort_order'),
  );
}

class DiningTable {
  const DiningTable({
    required this.id,
    required this.name,
    this.area = '',
    this.seats = 4,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final String area;
  final int seats;
  final int sortOrder;

  factory DiningTable.fromRow(Map<String, Object?> row) => DiningTable(
    id: row.stringOf('id'),
    name: row.stringOf('name'),
    area: row.stringOf('area'),
    seats: row.intOf('seats'),
    sortOrder: row.intOf('sort_order'),
  );
}

/// One dish on an order. [sentQuantity] is what the kitchen already has a
/// ticket for.
class OrderLine {
  const OrderLine({
    required this.id,
    required this.productId,
    required this.productName,
    required this.unitPriceCents,
    required this.quantity,
    this.sentQuantity = 0,
    this.notes,
  });

  final String id;
  final String productId;
  final String productName;
  final int unitPriceCents;
  final int quantity;
  final int sentQuantity;
  final String? notes;

  int get unsent => quantity - sentQuantity;
  int get totalCents => unitPriceCents * quantity;

  factory OrderLine.fromRow(Map<String, Object?> row) => OrderLine(
    id: row.stringOf('id'),
    productId: row.stringOf('product_id'),
    productName: row.stringOf('product_name'),
    unitPriceCents: row.intOf('unit_price_cents'),
    quantity: row.intOf('quantity'),
    sentQuantity: row.intOf('sent_quantity'),
    notes: row.stringOrNull('notes'),
  );
}

class RestaurantOrder {
  const RestaurantOrder({
    required this.id,
    required this.orderNumber,
    required this.type,
    required this.status,
    required this.createdAt,
    this.tableId,
    this.tableName,
    this.covers = 0,
    this.customerName,
    this.notes,
    this.saleId,
    this.totalCents = 0,
    this.lines = const [],
    this.deviceId,
    this.channelId,
    this.channelName,
    this.externalOrderId,
    this.upstreamId,
    this.channelStatus,
  });

  final String id;
  final String orderNumber;
  final OrderType type;
  final OrderStatus status;
  final DateTime createdAt;
  final String? tableId;
  final String? tableName;
  final int covers;
  final String? customerName;
  final String? notes;
  final String? saleId;
  final int totalCents;
  final List<OrderLine> lines;
  final String? deviceId;

  /// Online orders: the app, its order number, the connector's id for the
  /// order and where it stands with the app.
  final String? channelId;
  final String? channelName;
  final String? externalOrderId;
  final String? upstreamId;
  final ChannelOrderStatus? channelStatus;

  bool get isOnline => channelId != null;

  /// `Table 4`, `Takeaway #12`, `Delivery #13 · Ravi`, `Zomato #5821`.
  String get label => switch (type) {
    OrderType.dineIn => tableName ?? 'Table',
    OrderType.online =>
      '${channelName ?? 'Online'} #${externalOrderId ?? orderNumber}'
          '${customerName == null || customerName!.isEmpty ? '' : ' · $customerName'}',
    _ =>
      '${type.label} #$orderNumber'
          '${customerName == null || customerName!.isEmpty ? '' : ' · $customerName'}',
  };

  bool get hasUnsent => lines.any((l) => l.unsent != 0);

  factory RestaurantOrder.fromRow(
    Map<String, Object?> row, [
    List<OrderLine> lines = const [],
  ]) => RestaurantOrder(
    id: row.stringOf('id'),
    orderNumber: row.stringOf('order_number'),
    type: OrderType.parse(row.stringOrNull('order_type')),
    status: OrderStatus.parse(row.stringOrNull('status')),
    createdAt: row.dateOf('created_at'),
    tableId: row.stringOrNull('table_id'),
    tableName: row.stringOrNull('table_name'),
    covers: row.intOf('covers'),
    customerName: row.stringOrNull('customer_name'),
    notes: row.stringOrNull('notes'),
    saleId: row.stringOrNull('sale_id'),
    totalCents: row.intOf('total_cents'),
    deviceId: row.stringOrNull('device_id'),
    lines: lines,
    channelId: row.stringOrNull('channel_id'),
    channelName: row.stringOrNull('channel_name'),
    externalOrderId: row.stringOrNull('external_order_id'),
    upstreamId: row.stringOrNull('upstream_id'),
    channelStatus: ChannelOrderStatus.parse(row.stringOrNull('channel_status')),
  );
}

class KotLine {
  const KotLine({
    required this.productName,
    required this.quantity,
    this.notes,
  });

  final String productName;

  /// Negative on a cancellation ticket.
  final int quantity;
  final String? notes;
}

/// A kitchen order ticket: the new (or cancelled) dishes of one order for
/// one station.
class Kot {
  const Kot({
    required this.id,
    required this.orderId,
    required this.kotNumber,
    required this.orderLabel,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.lines,
    this.stationId,
    this.stationName,
    this.isCancel = false,
  });

  final String id;
  final String orderId;
  final String kotNumber;
  final String orderLabel;
  final KotStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<KotLine> lines;
  final String? stationId;
  final String? stationName;
  final bool isCancel;

  factory Kot.fromRow(Map<String, Object?> row, List<KotLine> lines) => Kot(
    id: row.stringOf('id'),
    orderId: row.stringOf('order_id'),
    kotNumber: row.stringOf('kot_number'),
    orderLabel: row.stringOf('order_label'),
    status: KotStatus.parse(row.stringOrNull('status')),
    createdAt: row.dateOf('created_at'),
    updatedAt: row.dateOf('updated_at'),
    stationId: row.stringOrNull('station_id'),
    stationName: row.stringOrNull('station_name'),
    isCancel: row.intOf('is_cancel') == 1,
    lines: lines,
  );
}

/// Plain-text kitchen ticket for a receipt printer: big order label, the
/// dishes with quantities and notes.
String formatKot(Kot kot, {int width = 42}) {
  final rule = '=' * width;
  String time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
  final out = StringBuffer()
    ..writeln(kot.isCancel ? '*** CANCEL ***' : 'KOT ${kot.kotNumber}')
    ..writeln(kot.orderLabel.toUpperCase());
  if (kot.isCancel) out.writeln('KOT ${kot.kotNumber}');
  out
    ..writeln([?kot.stationName, time(kot.createdAt)].join('  '))
    ..writeln(rule);
  for (final line in kot.lines) {
    out.writeln(
      '${line.quantity.abs().toString().padLeft(3)} x ${line.productName}',
    );
    if (line.notes != null && line.notes!.trim().isNotEmpty) {
      out.writeln('      > ${line.notes!.trim()}');
    }
  }
  out.writeln(rule);
  return out.toString();
}
