import 'package:sqflite/sqflite.dart';

import '../../../recipes/data/recipe_service.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/sync/sync_change.dart';
import '../../../../core/sync/sync_outbox.dart';
import '../../../../core/tax/gst.dart';
import '../../domain/invoice_sequence.dart';
import '../../domain/payment.dart';
import '../document_numbers.dart';
import '../../domain/sale.dart';
import '../../../../licensing/license_guard.dart';

class CheckoutRepository {
  CheckoutRepository({required this.database});

  final AppDatabase database;

  Future<String> nextInvoiceNumber(
    InvoiceSequenceReset reset,
    DateTime date,
  ) async {
    final db = await database.database;
    // A paired phone numbers its own invoices (e.g. `M1-INV-20261202-0001`).
    final device = SyncOutbox.invoicePrefix;
    final prefix = '$device${reset.prefixFor(date)}';
    final rows = await db.rawQuery(
      '''
      SELECT MAX(CAST(SUBSTR(invoice_number, ?) AS INTEGER)) AS last_sequence
      FROM sales
      WHERE invoice_number LIKE ?
      ''',
      [prefix.length + 1, '$prefix%'],
    );
    final last = (rows.first['last_sequence'] as int?) ?? 0;
    return '$device${reset.format(date, last + 1)}';
  }

  /// GST invoice number: one series per financial year, at most 16
  /// characters, e.g. `KP2627-0001` (`M1-KP2627-0001` on a paired phone).
  Future<String> nextGstInvoiceNumber(String shopPrefix, DateTime date) async {
    final db = await database.database;
    return nextDocumentNumber(
      db,
      table: 'sales',
      column: 'invoice_number',
      prefix:
          '${SyncOutbox.invoicePrefix}'
          '${GstFinancialYear.invoicePrefix(shopPrefix, date)}',
    );
  }

  Future<void> saveSale(Sale sale) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;

    await db.transaction((transaction) async {
      for (final item in sale.items) {
        final products = await transaction.query(
          'products',
          columns: ['stock_quantity', 'track_stock'],
          where: 'id = ? AND is_active = ?',
          whereArgs: [item.productId, 1],
          limit: 1,
        );

        if (products.isEmpty) {
          throw Exception('Product not found: ${item.productId}');
        }

        final availableStock = products.first['stock_quantity'] as int;

        // Made-to-order dishes: the count may go below zero.
        final tracked = (products.first['track_stock'] as int? ?? 1) == 1;
        if (tracked && availableStock < item.quantity) {
          throw Exception('Insufficient stock for product: ${item.productId}');
        }
      }

      await transaction.insert('sales', {
        'id': sale.id,
        'invoice_number': sale.invoiceNumber,
        'subtotal_cents': sale.subtotalCents,
        'discount_cents': sale.discountCents,
        'tax_cents': sale.taxCents,
        'total_cents': sale.totalCents,
        'payment_method': sale.isSplit
            ? PaymentMethod.splitValue
            : sale.paymentMethod.name,
        'created_at': sale.createdAt.toIso8601String(),
        'sync_status': sale.syncStatus,
        'customer_id': sale.customerId,
        'user_id': sale.userId,
        if (sale.gst case final gst?) ...{
          'document_type': gst.documentType.dbValue,
          'financial_year': gst.financialYear,
          'shop_gstin': gst.shopGstin,
          'buyer_gstin': gst.buyerGstin,
          'buyer_name': gst.buyerName,
          'place_of_supply': gst.placeOfSupply,
          'supply_type': gst.interState ? 'inter' : 'intra',
          'round_off_cents': gst.roundOffCents,
        },
        if (sale.channel case final online?) ...{
          'channel_id': online.channel.id,
          'channel_name': online.channel.name,
          'external_order_id': online.externalOrderId,
          'eco_gstin': online.channel.ecoGstin.isEmpty
              ? null
              : online.channel.ecoGstin,
          'eco_pays_gst': online.channel.ecoPaysGst ? 1 : 0,
        },
      }, conflictAlgorithm: ConflictAlgorithm.abort);

      for (final item in sale.items) {
        await transaction.insert('sale_items', {
          'id': item.id,
          'sale_id': item.saleId,
          'product_id': item.productId,
          'quantity': item.quantity,
          'unit_price_cents': item.unitPriceCents,
          'total_cents': item.totalCents,
          'unit_cost_cents': item.unitCostCents,
          if (item.hasGst) ...{
            'hsn_sac': item.hsnSac,
            'gst_rate_bp': item.gstRateBp,
            'taxable_cents': item.taxableCents,
            'cgst_cents': item.cgstCents,
            'sgst_cents': item.sgstCents,
            'igst_cents': item.igstCents,
            'cess_cents': item.cessCents,
          },
        }, conflictAlgorithm: ConflictAlgorithm.abort);

        await transaction.rawUpdate(
          '''
          UPDATE products
          SET stock_quantity = stock_quantity - ?
          WHERE id = ?
          ''',
          [item.quantity, item.productId],
        );

        await transaction.insert('stock_movements', {
          'id': '${sale.id}-${item.productId}',
          'product_id': item.productId,
          'movement_type': 'sale',
          'quantity': -item.quantity,
          'reference_id': sale.id,
          'created_at': sale.createdAt.toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.abort);
      }

      final createdAt = sale.createdAt.toIso8601String();
      // Dishes with a recipe use up their ingredients.
      final consumption = await RecipeService.consume(
        transaction,
        saleId: sale.id,
        items: [for (final item in sale.items) (item.productId, item.quantity)],
        createdAt: createdAt,
      );
      for (final payment in sale.payments) {
        await transaction.insert('sale_payments', {
          'id': payment.id,
          'sale_id': sale.id,
          'method': payment.method.name,
          'option_name': payment.optionName,
          'amount_cents': payment.amountCents,
          'reference': payment.reference,
          'tendered_cents': payment.tenderedCents,
          'change_cents': payment.changeCents,
          'created_at': createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.abort);
      }

      if (SyncOutbox.enabled) {
        await _recordSale(transaction, sale, consumption);
      }
    });
  }

  Future<void> _recordSale(
    Transaction txn,
    Sale sale,
    ConsumptionChange consumption,
  ) async {
    final customerId = sale.customerId;
    await SyncOutbox.record(
      txn,
      kind: 'sale',
      rows: [
        if (customerId != null)
          await SyncOutbox.rowOf(
            txn,
            'customers',
            customerId,
            mode: SyncRowMode.upsert,
          ),
        await SyncOutbox.rowOf(txn, 'sales', sale.id),
        for (final item in sale.items)
          await SyncOutbox.rowOf(txn, 'sale_items', item.id),
        for (final payment in sale.payments)
          await SyncOutbox.rowOf(txn, 'sale_payments', payment.id),
        for (final item in sale.items)
          await SyncOutbox.rowOf(
            txn,
            'stock_movements',
            '${sale.id}-${item.productId}',
          ),
        for (final id in consumption.movementIds)
          await SyncOutbox.rowOf(txn, 'stock_movements', id),
      ],
      deltas: [
        ...consumption.deltas,
        for (final item in sale.items)
          SyncDelta(
            'products',
            item.productId,
            'stock_quantity',
            -item.quantity,
          ),
      ],
    );
  }
}
