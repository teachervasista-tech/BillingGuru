# BillingGuru Database Schema

Complete documentation of the database structure and relationships.

> **2.0.0:** the authoritative schema is defined in
> `lib/core/database/migrations.dart` (current version 7). The tables added in
> 2.0.0 (expenses, customers, returns, settings) and the `effective_sales` /
> `effective_sale_items` reporting views are summarised in
> [Release 2.0.0](./11-release-2.0.0.md#schema-v5-new-and-changed). The actual
> file is `pos_billing.db` in the sqflite databases folder (shown in
> Settings → Data).

## Database Overview

BillingGuru uses SQLite for local data persistence with automatic schema initialization and migration support.

**Database File Location**:
- Windows: `%APPDATA%/billing_guru/billing_guru.db`
- macOS: `~/Library/Application Support/billing_guru/billing_guru.db`
- iOS: `Documents/billing_guru.db`
- Android: `/data/data/com.billing_guru/databases/billing_guru.db`

## Database Tables

### 1. Products Table

Stores product/item information.

```sql
CREATE TABLE products (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  sku TEXT UNIQUE NOT NULL,
  category_id TEXT NOT NULL,
  unit_price REAL NOT NULL,
  cost_price REAL,
  current_stock INTEGER DEFAULT 0,
  min_stock INTEGER DEFAULT 5,
  description TEXT,
  status TEXT DEFAULT 'active',
  is_active INTEGER DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (category_id) REFERENCES categories(id)
)
```

**Columns**:
- `id` - Unique product identifier (UUID)
- `name` - Product name
- `sku` - Stock Keeping Unit (barcode)
- `category_id` - Associated category
- `unit_price` - Selling price
- `cost_price` - Purchase cost
- `current_stock` - Available quantity
- `min_stock` - Low stock threshold
- `description` - Product details
- `status` - active/inactive/discontinued
- `is_active` - Boolean for quick filtering
- `created_at` - Creation timestamp
- `updated_at` - Last modification timestamp

**Indexes**:
```sql
CREATE INDEX idx_products_sku ON products(sku);
CREATE INDEX idx_products_category ON products(category_id);
CREATE INDEX idx_products_status ON products(status);
```

### 2. Categories Table

Product categories for organization.

```sql
CREATE TABLE categories (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  description TEXT,
  tax_rate REAL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Unique category identifier
- `name` - Category name
- `description` - Category description
- `tax_rate` - Optional category-specific tax rate
- `created_at` - Creation timestamp
- `updated_at` - Last modification timestamp

### 3. Sales Table

Completed sales transactions.

```sql
CREATE TABLE sales (
  id TEXT PRIMARY KEY,
  order_number TEXT UNIQUE NOT NULL,
  customer_name TEXT,
  transaction_date TEXT NOT NULL,
  subtotal REAL NOT NULL,
  tax_amount REAL NOT NULL,
  discount_amount REAL DEFAULT 0,
  total_amount REAL NOT NULL,
  payment_method TEXT NOT NULL,
  payment_status TEXT DEFAULT 'completed',
  notes TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Unique sale identifier
- `order_number` - Order/receipt number
- `customer_name` - Optional customer name
- `transaction_date` - Date of transaction
- `subtotal` - Sum before tax/discount
- `tax_amount` - Tax calculated
- `discount_amount` - Total discount applied
- `total_amount` - Final amount
- `payment_method` - How payment was made
- `payment_status` - completed/pending/cancelled
- `notes` - Additional transaction notes
- `created_at` - Record creation time
- `updated_at` - Last update time

**Indexes**:
```sql
CREATE INDEX idx_sales_date ON sales(transaction_date);
CREATE INDEX idx_sales_payment_method ON sales(payment_method);
CREATE INDEX idx_sales_status ON sales(payment_status);
```

### 4. Sale Items Table

Individual items in a sale transaction.

```sql
CREATE TABLE sale_items (
  id TEXT PRIMARY KEY,
  sale_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  product_name TEXT NOT NULL,
  quantity INTEGER NOT NULL,
  unit_price REAL NOT NULL,
  line_total REAL NOT NULL,
  discount REAL DEFAULT 0,
  tax_amount REAL DEFAULT 0,
  created_at TEXT NOT NULL,
  FOREIGN KEY (sale_id) REFERENCES sales(id) ON DELETE CASCADE,
  FOREIGN KEY (product_id) REFERENCES products(id)
)
```

**Columns**:
- `id` - Unique item identifier
- `sale_id` - Associated sale transaction
- `product_id` - Reference to product
- `product_name` - Product name (snapshot)
- `quantity` - Quantity sold
- `unit_price` - Price at time of sale
- `line_total` - quantity × unit_price
- `discount` - Item discount
- `tax_amount` - Tax on this item
- `created_at` - Record creation time

**Indexes**:
```sql
CREATE INDEX idx_sale_items_sale ON sale_items(sale_id);
CREATE INDEX idx_sale_items_product ON sale_items(product_id);
```

### 5. Stock Adjustments Table

History of inventory adjustments.

```sql
CREATE TABLE stock_adjustments (
  id TEXT PRIMARY KEY,
  product_id TEXT NOT NULL,
  adjustment_type TEXT NOT NULL,
  quantity_change INTEGER NOT NULL,
  reason TEXT,
  notes TEXT,
  previous_stock INTEGER NOT NULL,
  new_stock INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (product_id) REFERENCES products(id)
)
```

**Columns**:
- `id` - Unique adjustment identifier
- `product_id` - Product being adjusted
- `adjustment_type` - receipt/damage/return/correction/manual
- `quantity_change` - Positive or negative change
- `reason` - Adjustment reason
- `notes` - Additional details
- `previous_stock` - Stock before adjustment
- `new_stock` - Stock after adjustment
- `created_at` - When adjustment was made

**Indexes**:
```sql
CREATE INDEX idx_adjustments_product ON stock_adjustments(product_id);
CREATE INDEX idx_adjustments_date ON stock_adjustments(created_at);
```

### 6. Payment Methods Table

Supported payment types.

```sql
CREATE TABLE payment_methods (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  code TEXT UNIQUE NOT NULL,
  is_active INTEGER DEFAULT 1,
  accept_partial_payment INTEGER DEFAULT 0,
  requires_reference INTEGER DEFAULT 0,
  description TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Unique payment method identifier
- `name` - Display name (e.g., "Credit Card")
- `code` - System code (e.g., "CARD")
- `is_active` - Whether method is available
- `accept_partial_payment` - Allow partial payments
- `requires_reference` - Require reference number
- `description` - Payment method details
- `created_at` - Creation time
- `updated_at` - Last update time

**Default Payment Methods**:
- Cash (CASH)
- Card (CARD)
- UPI/Mobile (UPI)
- Cheque (CHEQUE)

### 7. Tax Rates Table

Tax configuration.

```sql
CREATE TABLE tax_rates (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  rate REAL NOT NULL,
  category_id TEXT,
  is_default INTEGER DEFAULT 0,
  is_active INTEGER DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (category_id) REFERENCES categories(id)
)
```

**Columns**:
- `id` - Unique tax rate identifier
- `name` - Tax name (GST, VAT, etc.)
- `rate` - Tax rate percentage
- `category_id` - Optional category-specific rate
- `is_default` - Default rate to use
- `is_active` - Whether rate is active
- `created_at` - Creation time
- `updated_at` - Last update time

### 8. Settings Table

Application configuration and preferences.

```sql
CREATE TABLE settings (
  id TEXT PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,
  value TEXT NOT NULL,
  data_type TEXT NOT NULL,
  category TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Unique setting identifier
- `key` - Setting key (e.g., "business_name")
- `value` - Setting value
- `data_type` - Type (string, number, boolean, json)
- `category` - Setting category
- `created_at` - Creation time
- `updated_at` - Last update time

**Common Settings**:
- `business_name` - Company name
- `business_address` - Address
- `business_phone` - Phone number
- `business_email` - Email
- `tax_id` - Tax registration
- `currency` - Currency code
- `default_tax_rate` - Default tax percentage
- `theme` - UI theme preference
- `language` - App language

### 9. Receipt Template Table

Custom receipt formatting.

```sql
CREATE TABLE receipt_templates (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  header_text TEXT,
  footer_text TEXT,
  show_logo INTEGER DEFAULT 1,
  show_business_details INTEGER DEFAULT 1,
  show_tax_id INTEGER DEFAULT 1,
  paper_width TEXT DEFAULT '80mm',
  font_size INTEGER DEFAULT 10,
  is_default INTEGER DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Unique template identifier
- `name` - Template name
- `header_text` - Receipt header message
- `footer_text` - Receipt footer message
- `show_logo` - Display logo
- `show_business_details` - Show contact info
- `show_tax_id` - Show tax ID
- `paper_width` - Receipt width (58mm, 80mm)
- `font_size` - Text size
- `is_default` - Default template
- `created_at` - Creation time
- `updated_at` - Last update time

### 10. Audit Log Table (Optional)

Track important changes for audit trail.

```sql
CREATE TABLE audit_logs (
  id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  action TEXT NOT NULL,
  old_value TEXT,
  new_value TEXT,
  user_id TEXT,
  created_at TEXT NOT NULL
)
```

**Columns**:
- `id` - Log entry identifier
- `entity_type` - Type of entity changed (product, sale, etc.)
- `entity_id` - ID of changed entity
- `action` - Action performed (create/update/delete)
- `old_value` - Previous value (JSON)
- `new_value` - New value (JSON)
- `user_id` - User performing action
- `created_at` - When change occurred

## Database Relationships

```
┌──────────────┐
│  Categories  │
└──────┬───────┘
       │
       │ 1:N
       ↓
┌──────────────────┐
│    Products      │
└────────┬─────────┘
         │
         │ 1:N
         ↓
    ┌─────────────────┐
    │   Sale Items    │
    └────────┬────────┘
             │
             │ N:1
             ↓
        ┌─────────┐
        │  Sales  │
        └────┬────┘
             │
             │ N:1
             ↓
    ┌─────────────────────┐
    │  Payment Methods    │
    └─────────────────────┘

    Stock Adjustments → Products (N:1)
    Tax Rates → Categories (N:1, optional)
    Settings (key-value store)
    Receipt Templates (configuration)
```

## Data Types

- **TEXT**: Strings, dates (ISO 8601 format)
- **REAL**: Decimal numbers (prices, tax rates)
- **INTEGER**: Whole numbers (quantities, flags)
- **BLOB**: Binary data (future for images)

## Constraints

**Primary Keys**: All tables use TEXT primary keys (UUIDs)

**Foreign Keys**: Enabled to maintain referential integrity

**Unique Constraints**:
- products.sku
- categories.name
- sales.order_number
- payment_methods.name
- payment_methods.code
- settings.key
- tax_rates.name

**NOT NULL Constraints**: Applied to essential fields

**Default Values**:
- `is_active`: 1 (true)
- `status`: 'active'
- `quantity`: 0

## Indexes

Strategic indexes for common queries:

```
products: sku, category_id, status
sales: transaction_date, payment_method, payment_status
sale_items: sale_id, product_id
stock_adjustments: product_id, created_at
```

## Database Operations

### Initialize Database

```dart
final db = await AppDatabase.instance.database;
```

### Insert Record

```dart
final id = await db.insert('products', productMap);
```

### Query Records

```dart
final products = await db.query(
  'products',
  where: 'category_id = ?',
  whereArgs: [categoryId],
);
```

### Update Record

```dart
await db.update(
  'products',
  productMap,
  where: 'id = ?',
  whereArgs: [productId],
);
```

### Delete Record

```dart
await db.delete(
  'products',
  where: 'id = ?',
  whereArgs: [productId],
);
```

### Transaction

```dart
await db.transaction((txn) async {
  // Multiple operations in transaction
  await txn.insert('products', product);
  await txn.insert('sales', sale);
});
```

## Backup & Recovery

**Backup Location**: 
User's Documents or cloud storage (configurable)

**Backup Contents**:
- Complete SQLite database file
- All tables and data
- Indexes and constraints

**Recovery Process**:
1. Delete current database file
2. Restore backup file
3. Reinitialize database
4. Reload data

## Performance Optimization

### Query Optimization
- Use indexes on frequently queried columns
- Limit result sets with WHERE clauses
- Use LIMIT for pagination

### Database Maintenance
- VACUUM to optimize file size
- ANALYZE to update statistics
- Regular backups to prevent data loss

### Batch Operations
```dart
await db.transaction((txn) async {
  for (var item in items) {
    await txn.insert('sale_items', item);
  }
});
```

## Schema v10: GST (4.0.0)

Added by `_v10Gst` in `lib/core/database/migrations.dart`. Rates are stored
in basis points (1800 = 18%). Amounts are in paise.

| Table | New columns |
|-------|-------------|
| `products` | `hsn_sac`, `gst_rate_bp` (filled from `tax_rate × 100`), `cess_rate_bp`, `price_includes_tax` (default 1) |
| `sale_items` | `hsn_sac`, `gst_rate_bp`, `taxable_cents`, `cgst_cents`, `sgst_cents`, `igst_cents`, `cess_cents`: the split frozen at sale time; NULL on non-GST sales |
| `sales` | `document_type` (`tax_invoice` / `bill_of_supply`, NULL = non-GST), `shop_gstin`, `buyer_gstin`, `buyer_name`, `place_of_supply` (state code), `supply_type` (`intra` / `inter`), `financial_year` (`2026-27`), `round_off_cents` |
| `sale_returns` | `credit_note_number` (returns of tax invoices only; unique) |

On a GST sale:

- `sales.subtotal_cents` is the total taxable value.
- `tax_cents` is the sum of all GST and cess.
- `total_cents` includes the round-off.
- `sale_items.total_cents` stays `unit_price_cents × quantity`, so with
  tax-inclusive prices it includes the tax.

GST settings live in `app_settings` under keys starting with `gst.`. The PC
sends them to paired phones with every catalog pull.

## Schema v11: payments and reconciliation (4.0.0)

Added by `_v11Payments`.

| Table / view | Purpose |
|--------------|---------|
| `sale_payments` | One row per tender: `sale_id`, `method` (`cash` / `card` / `upi` / `digital`), `option_name`, `amount_cents`, `reference` (UTR, last 4, approval code), `tendered_cents`, `change_cents`, `created_at`. Synced up with the sale. |
| `payment_lines` (view) | `sale_payments` joined to `sales`, plus one line `pay-<sale id>` for every sale without payment rows (sales before v11). Reports, day close and reconciliation read this view. |
| `sale_returns.refund_method` | Method the refund was paid with (the bill's method; cash for split bills). NULL on older returns, read as `sales.payment_method`. |
| `shifts` | Day closes: `device_id` (NULL = this device), `user_id`, `opened_at`, `closed_at`, opening / counted / expected cash, `variance_cents`, `totals_json` (per method), `notes`. Synced up. |
| `settlement_batches` | One imported statement file: `source` (`upi` / `card` / `bank`), `file_name`, `imported_at`. Local only. |
| `settlement_lines` | A credit on a statement: `txn_at`, `has_time`, `amount_cents`, `reference`, `description`, `fingerprint` (unique, so a statement imported twice adds nothing). Local only. |
| `payment_matches` | `payment_id` (a `payment_lines.id`, primary key) → `line_id`, `match_type` (`reference` / `amount` / `batch` / `manual`). Local only. |

`sales.payment_method` stays the bill's summary: the single method, or
`split` when it was paid more than one way.

## Schema v12: restaurant (4.0.0)

Added by `_v12Restaurant`. None of these tables have foreign keys, because
rows arrive from other devices in any order.

| Table / column | Purpose |
|----------------|---------|
| `products.track_stock` | 1 = stock is checked at sale (default); 0 = made to order, sells at any count |
| `product_categories.station_id` | Station that makes the category: NULL = first station, `-` = not for the kitchen |
| `kitchen_stations` | `name`, `printer_name` (tickets print there without asking), `sort_order`, `is_active` |
| `dining_tables` | `name`, `area`, `seats`, `sort_order`, `is_active` |
| `orders` | `order_number` (per day; `M1-` prefix on phones), `order_type` (`dine_in` / `takeaway` / `delivery`), `table_id`, `table_name`, `covers`, `customer_name`, `status` (`open` / `billed` / `cancelled`), `sale_id`, `total_cents`, `device_id`, `user_id`, `closed_at` |
| `order_items` | One line per product: `product_name`, `unit_price_cents`, `quantity`, `sent_quantity` (what the kitchen has a ticket for), `notes` |
| `kots` | Kitchen ticket: `kot_number` (per day), `station_id`, `station_name`, `order_label`, `is_cancel`, `status` (`new` / `preparing` / `ready` / `served` / `cancelled`) |
| `kot_items` | `product_name`, `quantity` (negative on a cancellation), `notes` |

**Sync.** All six new tables have `sync_rev` triggers and go down to phones
(order tables: only the last 2 days on a phone's first pull). Phones send
`orders` and `order_items` up as whole rows (upsert), `kots` and `kot_items`
as new rows, and ticket status changes as sets. The PC ignores a change to
an order that is already billed or cancelled, and a ticket status that would
move a ticket backwards.

## Schema v13: recipes and food cost (4.0.0)

Added by `_v13Recipes`.

| Table / column | Purpose |
|----------------|---------|
| `products.kind` | `item` (sold at the till, the default) or `ingredient` (only used in recipes, hidden from the till) |
| `products.unit` | How stock is counted: `pcs` (default), `g` or `ml`. Stock stays a whole number of this unit; `cost_price_cents` is per piece, per kg or per litre |
| `recipe_lines` | One ingredient of a dish: `product_id` (the dish), `ingredient_id`, `quantity` (REAL, per portion, in the ingredient's unit), `sort_order` |
| `stock_movements.note` | Reason for wastage or a count |

New `stock_movements.movement_type` values:

| Type | Written by | Quantity |
|------|------------|----------|
| `consumption` | Selling a dish with a recipe (id `<sale>-use-<ingredient>`, `reference_id` = sale) | negative |
| `consumption_void` | Voiding that sale | positive |
| `wastage` | Remove stock, ticked as wasted | negative |
| `stock_count` | Count stock: counted minus expected | either |

A dish's `cost_price_cents` is the cost of its recipe at the ingredients'
current cost prices. It is recomputed when the recipe is saved and when an
ingredient's cost changes on receiving stock.

**Sync.** `recipe_lines` has `sync_rev` triggers and goes down to phones;
deleted lines go down as tombstones. Ingredient stock changes from sales and
voids go up as deltas with the sale. Dish cost changes go up as sets.

## Schema v14: online ordering apps (4.0.0)

Added by `_v14Channels`.

| Table / column | Purpose |
|----------------|---------|
| `sales_channels` | Ordering apps. `zomato` and `swiggy` are created by the migration. `commission_bp`, `fee_cents`, `fee_gst_bp` (default 1800), `tds_bp` (default 10), `tcs_bp`, `eco_gstin`, `eco_pays_gst` (1 = section 9(5), no GST on the shop's bill), `payout_days`, `sort_order`, `is_active` |
| `channel_prices` | `id` = `<channel>\|<product>`. `price_cents` (NULL = shop price) and `is_available` per dish per app. A row exists only when the dish differs from the shop |
| `channel_payouts` | Imported payout report lines: `channel_id`, `external_order_id`, `paid_on`, `gross_cents`, `net_cents`, `reference` (UTR), `file_name`, `fingerprint` (UNIQUE, so files import once). PC only, not synced |
| `orders.channel_id`, `channel_name`, `external_order_id` | Online orders: the app and its order number |
| `orders.upstream_id`, `channel_status` | Connector orders: the aggregator's id, and `new` / `accepted` / `rejected` / `ready` |
| `sales.channel_id`, `channel_name`, `external_order_id`, `eco_gstin`, `eco_pays_gst` | Online bills. Payout matching uses (`channel_id`, `external_order_id`); GSTR-1 table 14 uses `eco_pays_gst` and `eco_gstin` |

The `online` payment method (`sale_payments.method`) is the app paying for
the order. `reference` holds the app's order number.

**Sync.** `sales_channels` and `channel_prices` have `sync_rev` triggers and
go down to phones. App prices set back to the shop price go down as
tombstones. The new `orders` and `sales` columns go up with the rows.
Connector settings (`channels.connector.*` in `app_settings`) stay on the
PC.

## Migration Strategy

Database versions managed in initialization:

```dart
onUpgrade: (db, oldVersion, newVersion) {
  // Run migrations based on version
  if (oldVersion < 2) {
    // Migration from v1 to v2
  }
}
```

---

For data access patterns, see [API Reference](./07-api-reference.md) or [Architecture](./05-architecture.md).
