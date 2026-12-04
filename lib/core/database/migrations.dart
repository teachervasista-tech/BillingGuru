import 'package:sqflite/sqflite.dart';

/// Schema version produced by [createBaselineSchema].
const int baselineSchemaVersion = 2;

/// One schema step. `appMigrations[n]` upgrades a database from n-1 to n.
typedef Migration = Future<void> Function(DatabaseExecutor db);

/// Ordered migrations. To change the schema, add the next version here; the
/// database version follows automatically ([latestSchemaVersion]).
final Map<int, Migration> appMigrations = {
  2: _v2CategoryAndOptionalBarcode,
  3: _v3StockMovementsAndSettings,
  4: _v4Expenses,
  5: _v5CustomersAndReturns,
  6: _v6Users,
  7: _v7CategoriesAndInstaller,
  8: _v8UserProfile,
  9: _v9Sync,
  10: _v10Gst,
  11: _v11Payments,
  12: _v12Restaurant,
  13: _v13Recipes,
  14: _v14Channels,
};

/// Tables the PC sends down to paired phones. Each carries a `sync_rev`
/// stamped by triggers from the `sync_meta` counter, so a pull can ask for
/// "everything changed since rev N" without any service having to know.
/// Parents come before children (stations before categories that use them,
/// orders before their items).
const syncedDownTables = [
  ..._v9SyncedTables,
  ..._v12SyncedTables,
  ..._v13SyncedTables,
  ..._v14SyncedTables,
];

/// Online ordering apps and their prices come from the PC.
const _v14SyncedTables = ['sales_channels', 'channel_prices'];

/// Recipes come from the PC.
const _v13SyncedTables = ['recipe_lines'];

const _v9SyncedTables = ['users', 'product_categories', 'products'];

/// Restaurant tables (v12). Order tables go both ways: phones push their
/// changes up, and every device gets everyone's orders down.
const _v12SyncedTables = [
  'kitchen_stations',
  'dining_tables',
  'orders',
  'order_items',
  'kots',
  'kot_items',
];

/// Busy tables a phone only needs recent rows of on its first pull.
const syncedDownRecentOnly = {'orders', 'order_items', 'kots', 'kot_items'};

/// Palette shared by product and expense category pickers (ARGB).
const categoryPalette = [
  0xFF5C6BC0,
  0xFF26A69A,
  0xFFEF6C00,
  0xFF8D6E63,
  0xFF29B6F6,
  0xFF78909C,
  0xFFEC407A,
  0xFF9E9E9E,
  0xFF66BB6A,
  0xFFAB47BC,
  0xFFFFCA28,
  0xFFEF5350,
];

/// Name used when a product has no category.
const defaultProductCategory = 'Other';

/// Built-in installer account. The default password is `installer`; it must
/// be changed at first sign-in. (Pre-computed PBKDF2 hash of "installer".)
const installerUsername = 'installer';
const installerDefaultPassword = 'installer';
const _installerDefaultHash =
    r'pbkdf2-sha256$60000$k/8EFQ0kCH+sNsi0hXivDA==$GQxwOH0u7/y9xeTYW7paf3Ae8g5GYfT0RqdYBhY2tWI=';

/// Built-in expense categories (id, name, ARGB color). `cat-stock` is used
/// when receiving stock with a cost.
const defaultExpenseCategories = [
  ('cat-rent', 'Rent', 0xFF5C6BC0),
  ('cat-utilities', 'Utilities', 0xFF26A69A),
  ('cat-salaries', 'Salaries', 0xFFEF6C00),
  ('cat-stock', 'Stock purchase', 0xFF8D6E63),
  ('cat-transport', 'Transport', 0xFF29B6F6),
  ('cat-maintenance', 'Maintenance', 0xFF78909C),
  ('cat-marketing', 'Marketing', 0xFFEC407A),
  ('cat-other', 'Other', 0xFF9E9E9E),
];
const stockPurchaseCategoryId = 'cat-stock';

int get latestSchemaVersion =>
    appMigrations.keys.fold(baselineSchemaVersion, (a, b) => a > b ? a : b);

/// Applies migrations in (from, to] order.
Future<void> runMigrations(
  DatabaseExecutor db, {
  required int from,
  required int to,
}) async {
  final versions = appMigrations.keys.where((v) => v > from && v <= to).toList()
    ..sort();
  for (final version in versions) {
    await appMigrations[version]!(db);
  }
}

/// Schema as of [baselineSchemaVersion]; used for fresh installs only.
Future<void> createBaselineSchema(DatabaseExecutor db) async {
  await _createProductsTable(db, 'products');
  await db.execute('''
    CREATE UNIQUE INDEX idx_products_barcode_unique
    ON products (barcode)
    WHERE barcode IS NOT NULL AND barcode != ''
  ''');

  await db.execute('''
    CREATE TABLE sales (
      id TEXT PRIMARY KEY,
      invoice_number TEXT NOT NULL UNIQUE,
      subtotal_cents INTEGER NOT NULL,
      discount_cents INTEGER NOT NULL,
      tax_cents INTEGER NOT NULL,
      total_cents INTEGER NOT NULL,
      payment_method TEXT NOT NULL,
      created_at TEXT NOT NULL,
      sync_status TEXT NOT NULL
    )
  ''');

  await db.execute('''
    CREATE TABLE sale_items (
      id TEXT PRIMARY KEY,
      sale_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      quantity INTEGER NOT NULL,
      unit_price_cents INTEGER NOT NULL,
      total_cents INTEGER NOT NULL,
      FOREIGN KEY (sale_id)
        REFERENCES sales (id)
        ON DELETE CASCADE,
      FOREIGN KEY (product_id)
        REFERENCES products (id)
    )
  ''');
}

Future<void> _createProductsTable(DatabaseExecutor db, String name) {
  return db.execute('''
    CREATE TABLE $name (
      id TEXT PRIMARY KEY,
      short_code TEXT NOT NULL UNIQUE,
      barcode TEXT,
      name TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'Other',
      image_path TEXT,
      price_cents INTEGER NOT NULL,
      tax_rate INTEGER NOT NULL,
      stock_quantity INTEGER NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1
    )
  ''');
}

Future<bool> hasColumn(DatabaseExecutor db, String table, String column) async {
  final columns = await db.rawQuery('PRAGMA table_info($table)');
  return columns.any((c) => c['name'] == column);
}

Future<void> addColumnIfMissing(
  DatabaseExecutor db,
  String table,
  String column,
  String definition,
) async {
  if (!await hasColumn(db, table, column)) {
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }
}

// v1 -> v2: product category, barcode made optional.
Future<void> _v2CategoryAndOptionalBarcode(DatabaseExecutor db) async {
  await addColumnIfMissing(
    db,
    'products',
    'category',
    "TEXT NOT NULL DEFAULT 'Other'",
  );

  await db.execute('PRAGMA defer_foreign_keys = ON');
  await _createProductsTable(db, 'products_new');
  await db.execute('''
    INSERT INTO products_new (
      id, short_code, barcode, name, category, image_path,
      price_cents, tax_rate, stock_quantity, is_active
    )
    SELECT
      id, short_code, barcode, name, category, image_path,
      price_cents, tax_rate, stock_quantity, is_active
    FROM products
  ''');
  await db.execute('DROP TABLE products');
  await db.execute('ALTER TABLE products_new RENAME TO products');
  await db.execute('''
    CREATE UNIQUE INDEX IF NOT EXISTS idx_products_barcode_unique
    ON products (barcode)
    WHERE barcode IS NOT NULL AND barcode != ''
  ''');
  await db.execute('PRAGMA defer_foreign_keys = OFF');
}

// v2 -> v3: stock movement ledger (previously only created on fresh installs,
// so some v2 databases lack it) and the runtime settings store.
Future<void> _v3StockMovementsAndSettings(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS stock_movements (
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL,
      movement_type TEXT NOT NULL,
      quantity INTEGER NOT NULL,
      reference_id TEXT,
      created_at TEXT NOT NULL,
      FOREIGN KEY (product_id)
        REFERENCES products (id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS app_settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_sales_created_at ON sales (created_at)
  ''');
}

// v3 -> v4: expenditure management and cost tracking.
Future<void> _v4Expenses(DatabaseExecutor db) async {
  await addColumnIfMissing(
    db,
    'products',
    'cost_price_cents',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await addColumnIfMissing(
    db,
    'sale_items',
    'unit_cost_cents',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await addColumnIfMissing(db, 'stock_movements', 'unit_cost_cents', 'INTEGER');
  await addColumnIfMissing(db, 'stock_movements', 'supplier', 'TEXT');
  await addColumnIfMissing(db, 'stock_movements', 'expense_id', 'TEXT');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS expense_categories (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL COLLATE NOCASE UNIQUE,
      color INTEGER NOT NULL,
      monthly_budget_cents INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      sort_order INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS recurring_expenses (
      id TEXT PRIMARY KEY,
      category_id TEXT NOT NULL,
      amount_cents INTEGER NOT NULL,
      payment_method TEXT NOT NULL,
      vendor TEXT,
      note TEXT,
      frequency TEXT NOT NULL,
      next_due_date TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      FOREIGN KEY (category_id) REFERENCES expense_categories (id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS expenses (
      id TEXT PRIMARY KEY,
      category_id TEXT NOT NULL,
      amount_cents INTEGER NOT NULL,
      tax_cents INTEGER NOT NULL DEFAULT 0,
      payment_method TEXT NOT NULL,
      vendor TEXT,
      reference_no TEXT,
      note TEXT,
      attachment_path TEXT,
      expense_date TEXT NOT NULL,
      created_at TEXT NOT NULL,
      recurring_id TEXT,
      FOREIGN KEY (category_id) REFERENCES expense_categories (id),
      FOREIGN KEY (recurring_id) REFERENCES recurring_expenses (id)
        ON DELETE SET NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_expenses_date ON expenses (expense_date)',
  );

  for (final (index, (id, name, color)) in defaultExpenseCategories.indexed) {
    await db.insert('expense_categories', {
      'id': id,
      'name': name,
      'color': color,
      'sort_order': index,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
}

// v4 -> v5: customers, voids/returns, and reporting views that net them out.
Future<void> _v5CustomersAndReturns(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS customers (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      phone TEXT,
      email TEXT,
      address TEXT,
      tax_id TEXT,
      notes TEXT,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_customers_name ON customers (name)',
  );

  await addColumnIfMissing(db, 'sales', 'customer_id', 'TEXT');
  await addColumnIfMissing(
    db,
    'sales',
    'status',
    "TEXT NOT NULL DEFAULT 'completed'",
  );
  await addColumnIfMissing(
    db,
    'sales',
    'refunded_cents',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await addColumnIfMissing(
    db,
    'sales',
    'refunded_tax_cents',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await addColumnIfMissing(
    db,
    'sale_items',
    'returned_quantity',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_sales_customer ON sales (customer_id)',
  );

  await db.execute('''
    CREATE TABLE IF NOT EXISTS sale_returns (
      id TEXT PRIMARY KEY,
      sale_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      reason TEXT,
      refund_cents INTEGER NOT NULL,
      refund_tax_cents INTEGER NOT NULL,
      created_at TEXT NOT NULL,
      FOREIGN KEY (sale_id) REFERENCES sales (id) ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS sale_return_items (
      id TEXT PRIMARY KEY,
      return_id TEXT NOT NULL,
      sale_item_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      quantity INTEGER NOT NULL,
      refund_cents INTEGER NOT NULL,
      FOREIGN KEY (return_id) REFERENCES sale_returns (id) ON DELETE CASCADE,
      FOREIGN KEY (sale_item_id) REFERENCES sale_items (id) ON DELETE CASCADE
    )
  ''');

  // Reports read these views so voided sales and returned items are
  // excluded everywhere without repeating the logic in every query.
  await db.execute('DROP VIEW IF EXISTS effective_sales');
  await db.execute('''
    CREATE VIEW effective_sales AS
    SELECT
      id,
      invoice_number,
      customer_id,
      payment_method,
      created_at,
      subtotal_cents,
      discount_cents,
      tax_cents - refunded_tax_cents AS tax_cents,
      total_cents - refunded_cents AS total_cents
    FROM sales
    WHERE status != 'voided'
  ''');
  await db.execute('DROP VIEW IF EXISTS effective_sale_items');
  await db.execute('''
    CREATE VIEW effective_sale_items AS
    SELECT
      si.id,
      si.sale_id,
      si.product_id,
      si.unit_price_cents,
      si.unit_cost_cents,
      si.quantity - si.returned_quantity AS quantity,
      si.total_cents - si.unit_price_cents * si.returned_quantity
        AS total_cents
    FROM sale_items si
    INNER JOIN sales s ON s.id = si.sale_id
    WHERE s.status != 'voided'
  ''');
}

// v5 -> v6: user accounts (admin / seller) and who made each sale.
Future<void> _v6Users(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      username TEXT NOT NULL COLLATE NOCASE UNIQUE,
      display_name TEXT NOT NULL,
      role TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      last_login_at TEXT
    )
  ''');
  await addColumnIfMissing(db, 'sales', 'user_id', 'TEXT');
}

// v6 -> v7: managed product categories (name, color, order, archive),
// seeded from the free-text categories already on products; built-in
// installer account.
Future<void> _v7CategoriesAndInstaller(DatabaseExecutor db) async {
  await _createInstallerAccount(db);

  await db.execute('''
    CREATE TABLE IF NOT EXISTS product_categories (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL COLLATE NOCASE UNIQUE,
      color INTEGER NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1
    )
  ''');
  final rows = await db.rawQuery('''
    SELECT DISTINCT TRIM(category) AS name FROM products
    WHERE TRIM(category) != ''
    ORDER BY name COLLATE NOCASE
  ''');
  final names = [
    for (final row in rows) row['name'] as String,
    defaultProductCategory,
  ];
  var order = 0;
  for (final name in names) {
    final inserted = await db.insert('product_categories', {
      'id': 'pcat-${order + 1}',
      'name': name,
      'color': categoryPalette[order % categoryPalette.length],
      'sort_order': order,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (inserted > 0) order++;
  }
}

// v7 -> v8: profile details captured when the first admin registers
// (Android first run).
Future<void> _v8UserProfile(DatabaseExecutor db) async {
  for (final column in ['first_name', 'last_name', 'email', 'phone']) {
    await addColumnIfMissing(db, 'users', column, 'TEXT');
  }
}

// v8 -> v9: phone <-> PC sync. Change counters for the catalog and users,
// tombstones for hard-deleted categories, paired devices (PC) and the
// outbox of changes waiting to be sent (phone).
Future<void> _v9Sync(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )
  ''');
  await db.insert('sync_meta', {
    'key': 'rev',
    'value': '0',
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_tombstones (
      table_name TEXT NOT NULL,
      row_id TEXT NOT NULL,
      sync_rev INTEGER NOT NULL,
      PRIMARY KEY (table_name, row_id)
    )
  ''');

  for (final table in _v9SyncedTables) {
    await _addSyncTriggers(db, table);
  }

  await addColumnIfMissing(db, 'sales', 'device_id', 'TEXT');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS paired_devices (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      invoice_prefix TEXT NOT NULL UNIQUE,
      key_b64 TEXT NOT NULL,
      paired_at TEXT NOT NULL,
      last_seen_at TEXT,
      revoked INTEGER NOT NULL DEFAULT 0
    )
  ''');

  // PC: every phone change already applied, so a retried push is skipped.
  await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_applied (
      id TEXT PRIMARY KEY,
      device_id TEXT NOT NULL,
      applied_at TEXT NOT NULL
    )
  ''');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_outbox (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      kind TEXT NOT NULL,
      payload_json TEXT NOT NULL,
      created_at TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending',
      error TEXT,
      sent_at TEXT
    )
  ''');
}

// v9 -> v10: Indian GST. Products carry HSN/SAC, rate (basis points), cess
// and whether the price includes tax; each sale line freezes its tax split;
// sales record the buyer, place of supply and document type; returns of a
// tax invoice get a credit note number.
Future<void> _v10Gst(DatabaseExecutor db) async {
  await addColumnIfMissing(db, 'products', 'hsn_sac', 'TEXT');
  final addedRate = !await hasColumn(db, 'products', 'gst_rate_bp');
  await addColumnIfMissing(
    db,
    'products',
    'gst_rate_bp',
    'INTEGER NOT NULL DEFAULT 0',
  );
  if (addedRate) {
    await db.execute(
      'UPDATE products SET gst_rate_bp = '
      'MAX(0, MIN(10000, COALESCE(tax_rate, 0) * 100))',
    );
  }
  await addColumnIfMissing(
    db,
    'products',
    'cess_rate_bp',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await addColumnIfMissing(
    db,
    'products',
    'price_includes_tax',
    'INTEGER NOT NULL DEFAULT 1',
  );

  for (final column in [
    'gst_rate_bp',
    'taxable_cents',
    'cgst_cents',
    'sgst_cents',
    'igst_cents',
    'cess_cents',
  ]) {
    await addColumnIfMissing(db, 'sale_items', column, 'INTEGER');
  }
  await addColumnIfMissing(db, 'sale_items', 'hsn_sac', 'TEXT');

  for (final column in [
    'document_type',
    'shop_gstin',
    'buyer_gstin',
    'buyer_name',
    'place_of_supply',
    'supply_type',
    'financial_year',
  ]) {
    await addColumnIfMissing(db, 'sales', column, 'TEXT');
  }
  await addColumnIfMissing(
    db,
    'sales',
    'round_off_cents',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_sales_fy ON sales (financial_year)',
  );

  await addColumnIfMissing(db, 'sale_returns', 'credit_note_number', 'TEXT');
  await db.execute('''
    CREATE UNIQUE INDEX IF NOT EXISTS idx_sale_returns_credit_note
    ON sale_returns (credit_note_number)
    WHERE credit_note_number IS NOT NULL
  ''');
}

// v10 -> v11: payments. A sale can be paid with several tenders
// (`sale_payments`); `payment_lines` also covers older sales that have none.
// Till sessions (`shifts`) record day close; imported bank/UPI/card
// statements (`settlement_*`) are matched to payments (`payment_matches`).
Future<void> _v11Payments(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS sale_payments (
      id TEXT PRIMARY KEY,
      sale_id TEXT NOT NULL,
      method TEXT NOT NULL,
      option_name TEXT,
      amount_cents INTEGER NOT NULL,
      reference TEXT,
      tendered_cents INTEGER,
      change_cents INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      FOREIGN KEY (sale_id) REFERENCES sales (id) ON DELETE CASCADE
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_sale_payments_sale ON sale_payments (sale_id)',
  );

  await db.execute('DROP VIEW IF EXISTS payment_lines');
  await db.execute('''
    CREATE VIEW payment_lines AS
    SELECT sp.id, sp.sale_id, sp.method, sp.option_name, sp.amount_cents,
           sp.reference, sp.tendered_cents, sp.change_cents,
           s.created_at, s.device_id, s.status, s.invoice_number
    FROM sale_payments sp
    INNER JOIN sales s ON s.id = sp.sale_id
    UNION ALL
    SELECT 'pay-' || s.id, s.id, s.payment_method, NULL, s.total_cents,
           NULL, NULL, 0, s.created_at, s.device_id, s.status,
           s.invoice_number
    FROM sales s
    WHERE NOT EXISTS (SELECT 1 FROM sale_payments sp WHERE sp.sale_id = s.id)
  ''');

  await addColumnIfMissing(db, 'sale_returns', 'refund_method', 'TEXT');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS shifts (
      id TEXT PRIMARY KEY,
      device_id TEXT,
      user_id TEXT,
      opened_at TEXT NOT NULL,
      closed_at TEXT NOT NULL,
      opening_cash_cents INTEGER NOT NULL DEFAULT 0,
      counted_cash_cents INTEGER NOT NULL DEFAULT 0,
      expected_cash_cents INTEGER NOT NULL DEFAULT 0,
      variance_cents INTEGER NOT NULL DEFAULT 0,
      totals_json TEXT NOT NULL,
      notes TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_shifts_closed ON shifts (closed_at)',
  );

  await db.execute('''
    CREATE TABLE IF NOT EXISTS settlement_batches (
      id TEXT PRIMARY KEY,
      source TEXT NOT NULL,
      method TEXT NOT NULL,
      file_name TEXT,
      imported_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS settlement_lines (
      id TEXT PRIMARY KEY,
      batch_id TEXT NOT NULL,
      method TEXT NOT NULL,
      txn_at TEXT NOT NULL,
      has_time INTEGER NOT NULL DEFAULT 0,
      amount_cents INTEGER NOT NULL,
      reference TEXT,
      description TEXT,
      fingerprint TEXT NOT NULL UNIQUE,
      FOREIGN KEY (batch_id) REFERENCES settlement_batches (id)
        ON DELETE CASCADE
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_settlement_lines_at '
    'ON settlement_lines (txn_at)',
  );
  await db.execute('''
    CREATE TABLE IF NOT EXISTS payment_matches (
      payment_id TEXT PRIMARY KEY,
      line_id TEXT NOT NULL,
      match_type TEXT NOT NULL,
      matched_at TEXT NOT NULL,
      FOREIGN KEY (line_id) REFERENCES settlement_lines (id)
        ON DELETE CASCADE
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_payment_matches_line '
    'ON payment_matches (line_id)',
  );
}

/// Change counter and tombstone triggers for a table the PC sends down.
Future<void> _addSyncTriggers(DatabaseExecutor db, String table) async {
  const bump =
      "UPDATE sync_meta SET value = CAST(value AS INTEGER) + 1 WHERE key = 'rev';";
  const current =
      "(SELECT CAST(value AS INTEGER) FROM sync_meta WHERE key = 'rev')";
  await addColumnIfMissing(db, table, 'sync_rev', 'INTEGER NOT NULL DEFAULT 0');
  await db.execute('''
    CREATE TRIGGER IF NOT EXISTS ${table}_sync_ins AFTER INSERT ON $table
    BEGIN
      $bump
      UPDATE $table SET sync_rev = $current WHERE id = NEW.id;
      DELETE FROM sync_tombstones
        WHERE table_name = '$table' AND row_id = NEW.id;
    END
  ''');
  // Recursive triggers are off, so the inner UPDATE does not fire this
  // trigger again.
  await db.execute('''
    CREATE TRIGGER IF NOT EXISTS ${table}_sync_upd AFTER UPDATE ON $table
    BEGIN
      $bump
      UPDATE $table SET sync_rev = $current WHERE id = NEW.id;
    END
  ''');
  await db.execute('''
    CREATE TRIGGER IF NOT EXISTS ${table}_sync_del AFTER DELETE ON $table
    BEGIN
      $bump
      INSERT OR REPLACE INTO sync_tombstones (table_name, row_id, sync_rev)
        VALUES ('$table', OLD.id, $current);
    END
  ''');
  // Existing rows count as changed once, so a first pull gets them all.
  await db.execute('UPDATE $table SET sync_rev = 0');
}

// v11 -> v12: restaurant. Kitchen stations (each with an optional printer)
// and the categories they cook; dining tables; orders with their items,
// kitchen tickets (KOTs) and ticket lines. Products can be sold without
// tracking stock (dishes made to order).
Future<void> _v12Restaurant(DatabaseExecutor db) async {
  await addColumnIfMissing(
    db,
    'products',
    'track_stock',
    'INTEGER NOT NULL DEFAULT 1',
  );
  await addColumnIfMissing(db, 'product_categories', 'station_id', 'TEXT');

  await db.execute('''
    CREATE TABLE IF NOT EXISTS kitchen_stations (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      printer_name TEXT,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS dining_tables (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      area TEXT NOT NULL DEFAULT '',
      seats INTEGER NOT NULL DEFAULT 4,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  // No foreign keys: rows arrive from other devices in any order.
  await db.execute('''
    CREATE TABLE IF NOT EXISTS orders (
      id TEXT PRIMARY KEY,
      order_number TEXT NOT NULL,
      order_type TEXT NOT NULL,
      table_id TEXT,
      table_name TEXT,
      covers INTEGER NOT NULL DEFAULT 0,
      customer_name TEXT,
      notes TEXT,
      status TEXT NOT NULL DEFAULT 'open',
      sale_id TEXT,
      total_cents INTEGER NOT NULL DEFAULT 0,
      device_id TEXT,
      user_id TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      closed_at TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_orders_status ON orders (status)',
  );
  await db.execute('''
    CREATE TABLE IF NOT EXISTS order_items (
      id TEXT PRIMARY KEY,
      order_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      product_name TEXT NOT NULL,
      unit_price_cents INTEGER NOT NULL,
      quantity INTEGER NOT NULL,
      sent_quantity INTEGER NOT NULL DEFAULT 0,
      notes TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_order_items_order ON order_items (order_id)',
  );
  await db.execute('''
    CREATE TABLE IF NOT EXISTS kots (
      id TEXT PRIMARY KEY,
      order_id TEXT NOT NULL,
      kot_number TEXT NOT NULL,
      station_id TEXT,
      station_name TEXT,
      order_label TEXT NOT NULL,
      is_cancel INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'new',
      device_id TEXT,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_kots_status ON kots (status, created_at)',
  );
  await db.execute('''
    CREATE TABLE IF NOT EXISTS kot_items (
      id TEXT PRIMARY KEY,
      kot_id TEXT NOT NULL,
      order_item_id TEXT,
      product_name TEXT NOT NULL,
      quantity INTEGER NOT NULL,
      notes TEXT
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_kot_items_kot ON kot_items (kot_id)',
  );

  for (final table in _v12SyncedTables) {
    await _addSyncTriggers(db, table);
  }
}

// v13 -> v14: online orders (Zomato, Swiggy and others). The apps, what
// they keep from each order, dish prices on each app; orders and sales
// remember the app and its order number; imported payout reports.
Future<void> _v14Channels(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS sales_channels (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      commission_bp INTEGER NOT NULL DEFAULT 0,
      fee_cents INTEGER NOT NULL DEFAULT 0,
      fee_gst_bp INTEGER NOT NULL DEFAULT 1800,
      tds_bp INTEGER NOT NULL DEFAULT 10,
      tcs_bp INTEGER NOT NULL DEFAULT 0,
      eco_gstin TEXT,
      eco_pays_gst INTEGER NOT NULL DEFAULT 1,
      payout_days INTEGER NOT NULL DEFAULT 7,
      sort_order INTEGER NOT NULL DEFAULT 0,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  final now = DateTime.now().toIso8601String();
  for (final (i, id, name) in [
    (0, 'zomato', 'Zomato'),
    (1, 'swiggy', 'Swiggy'),
  ]) {
    await db.insert('sales_channels', {
      'id': id,
      'name': name,
      'sort_order': i,
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  await db.execute('''
    CREATE TABLE IF NOT EXISTS channel_prices (
      id TEXT PRIMARY KEY,
      channel_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      price_cents INTEGER,
      is_available INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_channel_prices_channel '
    'ON channel_prices (channel_id)',
  );
  await db.execute('''
    CREATE TABLE IF NOT EXISTS channel_payouts (
      id TEXT PRIMARY KEY,
      channel_id TEXT NOT NULL,
      external_order_id TEXT NOT NULL,
      paid_on TEXT,
      gross_cents INTEGER,
      net_cents INTEGER NOT NULL,
      reference TEXT,
      file_name TEXT,
      fingerprint TEXT NOT NULL UNIQUE,
      imported_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_channel_payouts_order '
    'ON channel_payouts (channel_id, external_order_id)',
  );
  for (final column in [
    'channel_id',
    'channel_name',
    'external_order_id',
    'upstream_id',
    'channel_status',
  ]) {
    await addColumnIfMissing(db, 'orders', column, 'TEXT');
  }
  for (final column in [
    'channel_id',
    'channel_name',
    'external_order_id',
    'eco_gstin',
  ]) {
    await addColumnIfMissing(db, 'sales', column, 'TEXT');
  }
  await addColumnIfMissing(
    db,
    'sales',
    'eco_pays_gst',
    'INTEGER NOT NULL DEFAULT 0',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_sales_channel_order '
    'ON sales (channel_id, external_order_id)',
  );
  for (final table in _v14SyncedTables) {
    await _addSyncTriggers(db, table);
  }
}

// v12 -> v13: recipes and food cost. Products can be ingredients (hidden
// from the PoS) counted in pieces, grams or millilitres; a dish's recipe
// lists what one portion uses. Stock movements get a note (wastage reason).
Future<void> _v13Recipes(DatabaseExecutor db) async {
  await addColumnIfMissing(
    db,
    'products',
    'kind',
    "TEXT NOT NULL DEFAULT 'item'",
  );
  await addColumnIfMissing(
    db,
    'products',
    'unit',
    "TEXT NOT NULL DEFAULT 'pcs'",
  );
  await addColumnIfMissing(db, 'stock_movements', 'note', 'TEXT');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS recipe_lines (
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL,
      ingredient_id TEXT NOT NULL,
      quantity REAL NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_recipe_lines_product '
    'ON recipe_lines (product_id)',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_recipe_lines_ingredient '
    'ON recipe_lines (ingredient_id)',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_stock_movements_type '
    'ON stock_movements (movement_type, created_at)',
  );
  for (final table in _v13SyncedTables) {
    await _addSyncTriggers(db, table);
  }
}

/// Part of v7: the installer account that sets the system up.
Future<void> _createInstallerAccount(DatabaseExecutor db) async {
  await addColumnIfMissing(
    db,
    'users',
    'must_change_password',
    'INTEGER NOT NULL DEFAULT 0',
  );
  final existing = await db.query(
    'users',
    columns: ['id'],
    where: "role = 'installer'",
    limit: 1,
  );
  if (existing.isNotEmpty) return;
  final taken = await db.query(
    'users',
    columns: ['id'],
    where: 'username = ?',
    whereArgs: [installerUsername],
  );
  await db.insert('users', {
    'id': 'user-installer',
    'username': taken.isEmpty ? installerUsername : '${installerUsername}1',
    'display_name': 'Installer',
    'role': 'installer',
    'password_hash': _installerDefaultHash,
    'is_active': 1,
    'must_change_password': 1,
    'created_at': DateTime.now().toIso8601String(),
  });
}
