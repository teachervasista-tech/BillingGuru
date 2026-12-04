import '../../../recipes/data/recipe_service.dart';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/database/row_reader.dart';
import '../../../../core/sync/sync_change.dart';
import '../../../../core/sync/sync_outbox.dart';
import '../../../../core/tax/gst.dart';
import '../../../channels/domain/sales_channel.dart';
import '../../../checkout/data/document_numbers.dart';
import '../../../checkout/domain/sale.dart';
import '../../../checkout/domain/payment.dart';
import '../../../checkout/domain/sale_item.dart';
import '../../../checkout/domain/sale_payment.dart';
import '../../domain/sales_period.dart';
import '../models/sale_summary.dart';
import '../../../../licensing/license_guard.dart';

/// GST details stored on a `sales` row, or null for non-GST sales.
SaleGst? saleGstFromRow(Map<String, Object?> map) {
  final type = GstDocumentType.parse(map.stringOrNull('document_type'));
  if (type == null) return null;
  return SaleGst(
    documentType: type,
    financialYear: map.stringOf('financial_year'),
    shopGstin: map.stringOrNull('shop_gstin'),
    buyerGstin: map.stringOrNull('buyer_gstin'),
    buyerName: map.stringOrNull('buyer_name'),
    placeOfSupply: map.stringOrNull('place_of_supply'),
    interState: map.stringOrNull('supply_type') == 'inter',
    roundOffCents: map.intOf('round_off_cents'),
  );
}

class SalesLocalService {
  SalesLocalService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  static const _selectSales = '''
    SELECT s.*, c.name AS customer_name, u.display_name AS seller_name
    FROM sales s
    LEFT JOIN customers c ON c.id = s.customer_id
    LEFT JOIN users u ON u.id = s.user_id
  ''';

  Future<List<SaleSummary>> getSales({
    String search = '',
    SalesDateRange? range,
    String? customerId,
  }) async {
    final db = await database.database;
    final trimmedSearch = search.trim();

    final conditions = <String>[];
    final arguments = <Object?>[];
    if (trimmedSearch.isNotEmpty) {
      conditions.add('(s.invoice_number LIKE ? OR c.name LIKE ?)');
      arguments.addAll(['%$trimmedSearch%', '%$trimmedSearch%']);
    }
    // created_at is stored as a local ISO-8601 string, which sorts correctly.
    if (range != null) {
      conditions.add(DateRange.sqlClause('s.created_at'));
      arguments.addAll(range.sqlArgs);
    }
    if (customerId != null) {
      conditions.add('s.customer_id = ?');
      arguments.add(customerId);
    }

    final rows = await db.rawQuery('''
      $_selectSales
      ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      ORDER BY s.created_at DESC
      ''', arguments);

    final splits = await _splitTotals(
      db,
      rows
          .where((r) => r['payment_method'] == PaymentMethod.splitValue)
          .map((r) => r.stringOf('id'))
          .toList(),
    );
    return [for (final row in rows) _fromMap(row, splits[row['id']])];
  }

  /// Per-method amounts of split bills.
  Future<Map<String, Map<PaymentMethod, int>>> _splitTotals(
    DatabaseExecutor db,
    List<String> saleIds,
  ) async {
    final result = <String, Map<PaymentMethod, int>>{};
    for (var start = 0; start < saleIds.length; start += 500) {
      final chunk = saleIds.skip(start).take(500).toList();
      final rows = await db.rawQuery('''
        SELECT sale_id, method, SUM(amount_cents) AS amount
        FROM sale_payments
        WHERE sale_id IN (${List.filled(chunk.length, '?').join(',')})
        GROUP BY sale_id, method
      ''', chunk);
      for (final row in rows) {
        final method = PaymentMethod.tryParse(row.stringOf('method'));
        if (method == null) continue;
        result.putIfAbsent(row.stringOf('sale_id'), () => {})[method] = row
            .intOf('amount');
      }
    }
    return result;
  }

  Future<List<SalePayment>> getSalePayments(String saleId) async {
    final db = await database.database;
    final rows = await db.query(
      'sale_payments',
      where: 'sale_id = ?',
      whereArgs: [saleId],
      orderBy: 'rowid',
    );
    return [
      for (final row in rows)
        SalePayment(
          id: row.stringOf('id'),
          saleId: saleId,
          method:
              PaymentMethod.tryParse(row.stringOf('method')) ??
              PaymentMethod.digital,
          amountCents: row.intOf('amount_cents'),
          optionName: row.stringOrNull('option_name'),
          reference: row.stringOrNull('reference'),
          tenderedCents: row.intOrNull('tendered_cents'),
          changeCents: row.intOf('change_cents'),
        ),
    ];
  }

  Future<SaleSummary?> getSaleById(String saleId) async {
    final db = await database.database;

    final rows = await db.rawQuery('$_selectSales WHERE s.id = ? LIMIT 1', [
      saleId,
    ]);

    if (rows.isEmpty) return null;
    final splits = await _splitTotals(db, [saleId]);
    return _fromMap(
      rows.first,
      rows.first['payment_method'] == PaymentMethod.splitValue
          ? splits[saleId]
          : null,
    );
  }

  Future<List<SaleItem>> getSaleItems(String saleId) async {
    final db = await database.database;

    final rows = await db.rawQuery(
      '''
      SELECT si.*, p.name AS product_name
      FROM sale_items si
      LEFT JOIN products p ON p.id = si.product_id
      WHERE si.sale_id = ?
      ORDER BY si.rowid ASC
      ''',
      [saleId],
    );

    return rows
        .map(
          (map) => SaleItem(
            id: map.stringOf('id'),
            saleId: map.stringOf('sale_id'),
            productId: map.stringOf('product_id'),
            quantity: map.intOf('quantity'),
            unitPriceCents: map.intOf('unit_price_cents'),
            totalCents: map.intOf('total_cents'),
            productName: map.stringOrNull('product_name'),
            unitCostCents: map.intOf('unit_cost_cents'),
            returnedQuantity: map.intOf('returned_quantity'),
            hsnSac: map.stringOrNull('hsn_sac'),
            gstRateBp: map.intOrNull('gst_rate_bp'),
            taxableCents: map.intOrNull('taxable_cents'),
            cgstCents: map.intOf('cgst_cents'),
            sgstCents: map.intOf('sgst_cents'),
            igstCents: map.intOf('igst_cents'),
            cessCents: map.intOf('cess_cents'),
          ),
        )
        .toList();
  }

  /// Cancels the whole sale: restocks every unit not yet returned and
  /// refunds the remaining amount.
  Future<void> voidSale(String saleId, {String? reason}) async {
    LicenseGuard.ensureCanEdit();
    final db = await database.database;
    await db.transaction((txn) async {
      final sale = await _openSale(txn, saleId);
      final items = await txn.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleId],
      );
      final returns = {
        for (final item in items)
          if (item.intOf('quantity') > item.intOf('returned_quantity'))
            item.stringOf('id'):
                item.intOf('quantity') - item.intOf('returned_quantity'),
      };
      await _applyReturn(
        txn,
        sale: sale,
        items: items,
        quantities: returns,
        kind: 'void',
        reason: reason,
        forceFull: true,
      );
    });
  }

  /// Returns [quantities] (sale item id -> units) and refunds them,
  /// including their share of the sale's tax.
  Future<void> returnItems(
    String saleId,
    Map<String, int> quantities, {
    String? reason,
  }) async {
    LicenseGuard.ensureCanEdit();
    final requested = {
      for (final e in quantities.entries)
        if (e.value > 0) e.key: e.value,
    };
    if (requested.isEmpty) {
      throw ArgumentError('Choose at least one item to return.');
    }
    final db = await database.database;
    await db.transaction((txn) async {
      final sale = await _openSale(txn, saleId);
      final items = await txn.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [saleId],
      );
      await _applyReturn(
        txn,
        sale: sale,
        items: items,
        quantities: requested,
        kind: 'return',
        reason: reason,
      );
    });
  }

  Future<Map<String, Object?>> _openSale(Transaction txn, String saleId) async {
    final rows = await txn.query(
      'sales',
      where: 'id = ?',
      whereArgs: [saleId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Sale not found.');
    final status = SaleStatus.parse(rows.first.stringOf('status'));
    if (!status.isOpen) {
      throw StateError('This sale is already ${status.label.toLowerCase()}.');
    }
    return rows.first;
  }

  Future<void> _applyReturn(
    Transaction txn, {
    required Map<String, Object?> sale,
    required List<Map<String, Object?>> items,
    required Map<String, int> quantities,
    required String kind,
    String? reason,
    bool forceFull = false,
  }) async {
    final saleId = sale.stringOf('id');
    final returnId = _uuid.v4();
    final now = DateTime.now().toIso8601String();
    final byId = {for (final item in items) item.stringOf('id'): item};

    // GST sales refund each line's own frozen tax; older sales share the
    // sale's tax out in proportion to the refunded subtotal.
    final gstSale = sale['document_type'] != null;
    var refundSubtotal = 0;
    var gstRefundTax = 0;
    final lines = <({Map<String, Object?> item, int qty, int refund})>[];
    for (final entry in quantities.entries) {
      final item = byId[entry.key];
      if (item == null) throw StateError('Item is not part of this sale.');
      final available =
          item.intOf('quantity') - item.intOf('returned_quantity');
      if (entry.value > available) {
        throw StateError('Only $available unit(s) can be returned.');
      }
      final taxable = item.intOrNull('taxable_cents');
      if (gstSale && taxable != null) {
        final lineTax =
            item.intOf('cgst_cents') +
            item.intOf('sgst_cents') +
            item.intOf('igst_cents') +
            item.intOf('cess_cents');
        final quantity = item.intOf('quantity');
        final tax = (lineTax * entry.value / quantity).round();
        final gross = ((taxable + lineTax) * entry.value / quantity).round();
        refundSubtotal += gross - tax;
        gstRefundTax += tax;
        lines.add((item: item, qty: entry.value, refund: gross));
      } else {
        final refund = entry.value * item.intOf('unit_price_cents');
        refundSubtotal += refund;
        lines.add((item: item, qty: entry.value, refund: refund));
      }
    }

    final allReturned = items.every((item) {
      final already = item.intOf('returned_quantity');
      final now = quantities[item.stringOf('id')] ?? 0;
      return already + now >= item.intOf('quantity');
    });

    final saleTax = sale.intOf('tax_cents');
    final saleSubtotal = sale.intOf('subtotal_cents');
    final refundedSoFar = sale.intOf('refunded_cents');
    final refundedTaxSoFar = sale.intOf('refunded_tax_cents');

    int refundTax;
    int refundTotal;
    if (allReturned || forceFull) {
      // Settle exactly to the sale total to avoid rounding remainders.
      refundTax = saleTax - refundedTaxSoFar;
      refundTotal = sale.intOf('total_cents') - refundedSoFar;
    } else if (gstSale) {
      refundTax = gstRefundTax;
      refundTotal = refundSubtotal + refundTax;
    } else {
      refundTax = saleSubtotal == 0
          ? 0
          : (refundSubtotal * saleTax / saleSubtotal).round();
      refundTotal = refundSubtotal + refundTax;
    }

    // A return against a GST tax invoice is documented by a credit note. A
    // void cancels the invoice itself, so it gets none.
    String? creditNote;
    if (kind == 'return' &&
        sale['document_type'] == GstDocumentType.taxInvoice.dbValue) {
      creditNote = await nextDocumentNumber(
        txn,
        table: 'sale_returns',
        column: 'credit_note_number',
        prefix:
            '${SyncOutbox.invoicePrefix}'
            '${GstFinancialYear.creditNotePrefix(DateTime.now())}',
      );
    }

    await txn.insert('sale_returns', {
      'id': returnId,
      'sale_id': saleId,
      'kind': kind,
      'reason': (reason?.trim().isEmpty ?? true) ? null : reason!.trim(),
      'refund_cents': refundTotal,
      'refund_tax_cents': refundTax,
      'created_at': now,
      'credit_note_number': ?creditNote,
      // Refunds go back the way the bill was paid; split bills in cash.
      'refund_method': switch (sale['payment_method']) {
        final String m when PaymentMethod.tryParse(m) != null => m,
        _ => PaymentMethod.cash.name,
      },
    });

    final returnItemIds = <String>[];
    for (final line in lines) {
      final itemId = line.item.stringOf('id');
      final productId = line.item.stringOf('product_id');
      final returnItemId = _uuid.v4();
      returnItemIds.add(returnItemId);
      await txn.insert('sale_return_items', {
        'id': returnItemId,
        'return_id': returnId,
        'sale_item_id': itemId,
        'product_id': productId,
        'quantity': line.qty,
        'refund_cents': line.refund,
      });
      await txn.rawUpdate(
        'UPDATE sale_items SET returned_quantity = returned_quantity + ? '
        'WHERE id = ?',
        [line.qty, itemId],
      );
      await txn.rawUpdate(
        'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ?',
        [line.qty, productId],
      );
      await txn.insert('stock_movements', {
        'id': '$returnId-$itemId',
        'product_id': productId,
        'movement_type': kind,
        'quantity': line.qty,
        'reference_id': returnId,
        'created_at': now,
      });
    }

    final status = kind == 'void'
        ? SaleStatus.voided
        : allReturned
        ? SaleStatus.refunded
        : SaleStatus.partiallyRefunded;
    await txn.update(
      'sales',
      {
        'status': status.dbValue,
        'refunded_cents': refundedSoFar + refundTotal,
        'refunded_tax_cents': refundedTaxSoFar + refundTax,
      },
      where: 'id = ?',
      whereArgs: [saleId],
    );

    // A voided bill was never served: its dishes' ingredients go back. A
    // returned dish was made, so they stay used.
    final restored = kind == 'void'
        ? await RecipeService.restoreForVoid(
            txn,
            saleId: saleId,
            createdAt: now,
          )
        : ConsumptionChange.none;

    if (SyncOutbox.enabled) {
      await SyncOutbox.record(
        txn,
        kind: kind,
        rows: [
          await SyncOutbox.rowOf(txn, 'sale_returns', returnId),
          for (final id in returnItemIds)
            await SyncOutbox.rowOf(txn, 'sale_return_items', id),
          for (final line in lines)
            await SyncOutbox.rowOf(
              txn,
              'stock_movements',
              '$returnId-${line.item.stringOf('id')}',
            ),
          for (final id in restored.movementIds)
            await SyncOutbox.rowOf(txn, 'stock_movements', id),
        ],
        deltas: [
          ...restored.deltas,
          for (final line in lines) ...[
            SyncDelta(
              'sale_items',
              line.item.stringOf('id'),
              'returned_quantity',
              line.qty,
            ),
            SyncDelta(
              'products',
              line.item.stringOf('product_id'),
              'stock_quantity',
              line.qty,
            ),
          ],
          SyncDelta('sales', saleId, 'refunded_cents', refundTotal),
          SyncDelta('sales', saleId, 'refunded_tax_cents', refundTax),
        ],
        sets: [
          SyncSet('sales', saleId, {'status': status.dbValue}),
        ],
      );
    }
  }

  SaleSummary _fromMap(
    Map<String, Object?> map, [
    Map<PaymentMethod, int>? splitTotals,
  ]) {
    return SaleSummary(
      id: map.stringOf('id'),
      invoiceNumber: map.stringOf('invoice_number'),
      subtotalCents: map.intOf('subtotal_cents'),
      discountCents: map.intOf('discount_cents'),
      taxCents: map.intOf('tax_cents'),
      totalCents: map.intOf('total_cents'),
      paymentMethod: map.stringOf('payment_method'),
      createdAt: map.dateOf('created_at'),
      syncStatus: map.stringOf('sync_status'),
      status: SaleStatus.parse(map.stringOrNull('status')),
      refundedCents: map.intOf('refunded_cents'),
      customerId: map.stringOrNull('customer_id'),
      customerName: map.stringOrNull('customer_name'),
      sellerName: map.stringOrNull('seller_name'),
      gst: saleGstFromRow(map),
      splitTotals: splitTotals ?? const {},
      channel: map.stringOrNull('channel_id') == null
          ? null
          : BillChannel(
              channel: SalesChannel(
                id: map.stringOf('channel_id'),
                name: map.stringOf('channel_name', map.stringOf('channel_id')),
                ecoGstin: map.stringOf('eco_gstin'),
                ecoPaysGst: map.intOf('eco_pays_gst') == 1,
              ),
              externalOrderId: map.stringOrNull('external_order_id'),
            ),
    );
  }
}
