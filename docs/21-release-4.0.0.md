# Katha Pustakam 4.0.0: Release Notes (in progress)

Not released yet. This release is being built on the `release/4.0.0` branch
in phases. Each phase is added here when it lands.

| Phase | Area | Status |
|-------|------|--------|
| 1 | GST-compliant billing | Done |
| 2 | UPI and card payments, split bills, day close, reconciliation | Planned |
| 3 | Orders, kitchen tickets (KOT) and kitchen display (Restaurant module) | Planned |
| 4 | Recipes, ingredient stock and food cost (Restaurant module) | Planned |
| 5 | Zomato and Swiggy orders (manual first, then a connector) | Planned |

## Before you upgrade

- **Database update (v10).** It runs by itself the first time 4.0.0 starts.
  Make a backup first (Settings → Data → Back up now). A 4.0.0 backup cannot
  be restored into 3.x.
- **Update the PC and the phones together.**
- **Nothing changes until you switch GST billing on.** Shops that do not use
  GST keep the single tax percentage exactly as before.

## What's new

### GST billing (India)

Switch it on in **Settings → Tax → GST billing (India)** and enter:

- **Shop GSTIN.** It is checked as you type: 15 characters, a known state
  code and a correct check digit. The shop's state is taken from it.
- **Legal name**, **registration** (*Regular*, which issues tax invoices, or
  *Composition*, which issues bills of supply with no tax),
  **invoice prefix** (up to 4 letters or digits), the **GST rate for new
  products** and whether new products' **prices include GST**.
- **Round bill total to the nearest rupee** (on by default).

The card warns when products have a rate that is not a GST rate or have no
HSN/SAC code. Fix those in Products before billing.

**Products.** With GST on, the product form shows **HSN/SAC code**,
**GST rate** (0%, 0.25%, 3%, 5%, 12%, 18%, 28% or 40%) and **Price includes
GST**. The product spreadsheet import also reads the columns *HSN*,
*GST rate* and *Price includes GST* (yes/no). When upgrading, each product's
old tax percentage becomes its GST rate, and prices are treated as
GST-inclusive.

**Billing.**

- Each product is taxed at its own rate. The tax is split into **CGST and
  SGST**, or **IGST** when a business buyer is from another state.
- **Business (B2B) bills.** At checkout, type the buyer's GSTIN, or select a
  customer whose tax ID is a valid GSTIN. Leave the field empty for an
  ordinary customer bill.
- **Invoice numbers** follow the financial year and restart on 1 April, for
  example `KP2627-0001`. Paired phones keep their own prefix, for example
  `M1-KP2627-0001`. Numbers are never longer than 16 characters, as GST
  requires.
- **The printed bill** shows *TAX INVOICE* (or *BILL OF SUPPLY*), the shop's
  GSTIN, the buyer's GSTIN and place of supply, HSN/SAC and rate under each
  item, the taxable value, CGST/SGST or IGST, cess, round-off and a tax
  summary by rate.

**Returns and voids.**

- A return against a tax invoice gets a **credit note number**, for example
  `CN2627-0001`. It refunds that item's own GST.
- **Voiding** a bill cancels the invoice. It is reported as cancelled and has
  no credit note.

**GST returns.** **Reports → GST returns** shows a month's invoices,
cancelled bills, credit notes, taxable value and tax. **Export GSTR-1**
saves a ZIP file with the CSV files the GST offline tool imports:

| File | Contents |
|------|----------|
| `b2b.csv` | Invoices to registered buyers |
| `b2cs.csv` | Other bills, after returns |
| `cdnr.csv` | Credit notes to registered buyers |
| `hsn_b2b.csv`, `hsn_b2c.csv` | HSN summary |
| `docs.csv` | Documents issued |

Composition shops file CMP-08 instead, so they do not get this export.

**Phones.** Paired phones get the PC's GST settings at every sync, so their
bills follow the same rules. Change the settings on the PC only.

## Not included

- E-invoicing (IRN / e-invoice QR) and e-way bills.
- Discounts on GST bills (the app has no bill discount yet).
