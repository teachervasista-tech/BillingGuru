# Katha Pustakam 4.0.0: Release Notes (in progress)

Not released yet. This release is being built on the `release/4.0.0` branch
in phases. Each phase is added here when it lands.

| Phase | Area | Status |
|-------|------|--------|
| 1 | GST-compliant billing | Done |
| 2 | UPI and card payments, split bills, day close, reconciliation | Done |
| 3 | Orders, kitchen tickets (KOT) and kitchen display (Restaurant module) | Done |
| 4 | Recipes, ingredient stock and food cost (Restaurant module) | Done |
| 5 | Zomato and Swiggy orders (manual first, then a connector) | Done |

## Before you upgrade

- **Database update (v10 to v14).** It runs by itself the first time 4.0.0 starts.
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

### UPI and card payments, split bills

- **Pay by UPI.** A new payment option, *Pay by UPI*, is added. In
  **Settings → Payment options**, give a UPI option your shop's **UPI ID**
  (for example `shopname@okhdfcbank`). At checkout the screen then shows a
  **UPI QR code with the bill amount filled in**. The customer scans it with
  any UPI app, and you tap the payment button when the money arrives. There is
  no payment gateway, so the app does not see the payment itself.
- **Reference.** For UPI and card you can type the UTR, the last 4 digits of
  the card or the approval code. It prints on the bill and helps match the
  payment later.
- **Cash received and change.** For cash, type what the customer gave; the
  change is shown and printed.
- **Split a bill.** Tap **Split bill**, enter an amount, choose how that part
  is paid and tap **Add part**. Repeat until nothing is left to pay. The bill
  prints each payment. Sales history and reports show such bills as *Split*
  and count each part under its own method.
- **Refunds** are counted under the bill's payment method; for split bills,
  under cash.

### Day close

The new **Payments** screen (in the menu; switch it off in Settings →
Modules if you do not need it) has a **Day close** tab:

- What this till took since it was last closed, per payment method, with
  refunds and the number of bills and voids.
- Type the **opening cash** (float) and the **cash counted** in the drawer.
  The expected cash and whether the drawer is over or short are shown.
- **Close day and print** saves the count, starts a new session and prints a
  Z report. Past closes are listed and can be printed again.
- Each phone closes its own cash. On the PC, **Include paired phones** shows
  every till together (view only). Phones' closes are sent to the PC.

### Reconciliation

The **Reconciliation** tab (for users who can see reports) checks card and
UPI payments taken in the app against what reached the bank:

1. **Import statement**: a CSV or Excel (`.xlsx`) file from your bank, UPI
   app (PhonePe, Paytm, …) or card machine provider. The app finds the
   header row and guesses the date, credit/amount, reference and
   description columns; correct them if needed and check the preview. Only
   money in is imported. Importing the same statement again adds nothing.
2. The app then **matches** automatically:
   - by the **reference** (UTR, RRN, approval code) and amount,
   - then by the **same amount at about the same time** (within 3 hours, or
     the same day when the statement has no times), when there is exactly
     one candidate,
   - then a **card settlement** paid as one total for a day's card payments
     (up to 3 days later).
3. What is left is listed on both sides: **statement lines** without a bill
   (tap one to pick the bills it pays for; any difference, such as fees, is
   shown) and **payments not on a statement**. Matches can be undone from a
   line's menu.

The summary shows, per method, how much was taken and how much was found on
statements.

### Restaurant: tables, orders, kitchen tickets and kitchen display

Two new modules, both **off** until switched on in **Settings → Modules**:
**Orders** (tables and open orders) and **Kitchen** (the kitchen display).
With either on, **Settings → Restaurant** appears.

**Setting up (on the PC).** In Settings → Restaurant:

- **Kitchen stations**: where dishes are made, for example *Kitchen*,
  *Tandoor*, *Bar*. Give a station a **ticket printer** and its tickets
  print there by themselves. Without a printer they only show on the
  kitchen screen. With no station at all, every dish goes on one kitchen
  ticket.
- **Which station makes each category.** Categories use the first station
  unless you pick another. Choose **Not for the kitchen** for drinks from
  the fridge or packaged goods: they are billed but get no ticket.
- **Tables**: add them one by one (name, area, seats) or **Add several**
  (T1, T2, …). Paired phones get the setup from the PC.

**Products.** The product form has a new **Track stock** switch. Turn it
off for dishes made to order: they can always be sold, whatever the stock
count says (the count still goes down, so it can go below zero).

**Taking an order.**

1. Open **Orders**. Tap a free table, or **New takeaway** / **New
   delivery** (the customer's name or phone is optional).
2. The PoS opens with a bar at the top naming the order. Add dishes as
   usual. Tap a dish's name in the cart to add a **kitchen note** ("less
   spicy").
3. **Send to kitchen** saves the order and makes the tickets: one per
   station, with only what is new since the last ticket. Dishes taken off
   after they were sent get a **cancellation ticket**. **Save** keeps the
   order without sending anything.
4. Tap the table again to add more. The bar's menu has **Print bill** (a
   bill marked *not paid*, with a UPI QR code for the amount when a UPI
   option has a UPI ID), **Leave without saving** and **Cancel order**.
5. Bill as usual with **Checkout** (or **Print**). Anything not yet sent
   goes to the kitchen, and the order closes. The sale is an ordinary sale,
   with GST and split payments as before.

On the Orders screen a table shows its total, how long it has been open
and whether something is not sent yet. Its menu can **move the order to
another table** or cancel it.

**Kitchen display.** Tickets in three columns, **New**, **Preparing** and
**Ready** (one list on phones), with the dishes, quantities and notes.

- Tap a ticket to move it on. Its border turns amber after 10 minutes and
  red after 20.
- A ticket's menu can move it back a step or print it.
- Cancellation tickets are marked *CANCEL*. Tap one once it has been seen.
- Choose a station at the top to see only its tickets.

Run the kitchen display on the PC, or on a paired phone or tablet. While
the Orders or Kitchen screen is open, a phone syncs every 3 seconds instead
of every 10.

**Phones.** Orders and tickets made on a phone go to the PC, and the PC
sends every till's orders back down, so all devices see the same tables. A
newly paired phone gets the last two days of orders. When two devices change
the same order at the same moment, the later change wins.

### Recipes, ingredient stock and food cost

These appear when the Orders or Kitchen module is on.

**Ingredients.** In the product form, set **Type** to *Ingredient* and
choose how its stock is counted: pieces, grams or millilitres. Ingredients
do not appear at the till. Their cost price is per kg or per litre, as
suppliers quote it, and stock is received in kg or litres (2.5 kg is typed
as `2.5`).

**Recipes.** Open a dish in Products and choose **Recipe and food cost**.
List what one portion uses (for example 250 g rice and 20 ml oil). The
dialog shows the cost per portion, the food cost percentage and the margin
as you type. Saving sets the dish's cost price, so profit reports use it.
When an ingredient's cost changes on receiving stock, every dish that uses
it is re-priced.

**Selling and voiding.** Selling a dish with a recipe takes its ingredients
out of stock. Voiding the bill puts them back. Returns do not, because the
food was made.

**Wastage and stock counts.** In Inventory, **Adjust stock** now has three
choices:

- **Add**: receive stock, with a cost per piece, kg or litre.
- **Remove**: take stock out. Tick *Wasted or spoiled* for food thrown away,
  and give a reason if you like.
- **Count**: type what is on the shelf. The app records the difference.

**Food cost report.** Reports has a **Food cost** card for the chosen
period:

- **Food sales**: sales of dishes that have a recipe.
- **By recipe**: what the recipes say those dishes used.
- **Wasted**, and **Missing at counts**: a shortfall found at a stock count.
- **Actual food cost**: the sum of the three, as an amount and a percentage
  of food sales.

Below that come the dishes with their food cost percentage (over 40% in
red), the biggest ingredient costs, and **Buy soon**: ingredients that will
run out within 3 days at the last 14 days' pace, with how much to buy for a
week. Ingredient costs are today's average cost prices.

**Phones.** Recipes come down from the PC and are read-only on a phone.
Sales and voids on a phone use up and restore ingredients the same way, and
the stock changes reach the PC.

### Zomato, Swiggy and other ordering apps

These appear when the Orders module is on.

**Set up the apps.** Settings → Restaurant → *Online ordering apps* lists
Zomato and Swiggy. Add others with **+**. For each app, enter:

- its commission (% of the food value) and any fixed fee per order;
- GST on the commission (18%), TDS (0.1%) and TCS, if it deducts any;
- how many days it takes to pay;
- its GSTIN in your state.

Rates start at zero, so set them before checking payouts.

*The app pays the GST on food* is on by default. Restaurant food ordered
through an app is taxed under section 9(5): the app collects the 5% GST from
the customer and pays it, so the shop's bill carries no GST.

**Prices on each app.** The app's menu → **Prices on this app** sets a dish's
price on that app (blank = the shop price) and whether it can be ordered
there. **Save menu file** writes a CSV with item codes, names, categories,
prices, GST rates and availability, to upload to the app.

**Taking an order.** On Orders, choose **New online order**, pick the app
and type its order number. Add the dishes in the PoS; they are priced at the
app's prices. Send to the kitchen as usual.

At checkout the only choice is *Paid through Zomato* (or the other app). The
bill records the app and the order number, and prints *GST on this order is
paid by Zomato (sec. 9(5))*. Online bills show up in sales history as
*Online app*.

**GSTR-1.** Bills where the app pays the GST are left out of B2CS. They are
listed in a new file, `eco_9_5.csv` (table 14), by app: its GSTIN, name and
the net value of supplies. The GST card shows the total as *Via apps, GST
paid by app*. Check the table 14 layout with your accountant before filing.

**Online payouts.** Payments → **Online payouts** (on the PC) checks what
each app paid:

1. **Import payout report**: the CSV or Excel file the app sends. Choose the
   app, then the columns with the order number and the amount paid. Most
   reports are recognised by themselves. Importing the same file twice adds
   nothing.
2. Each online bill in the period shows the food value, what it should
   bring after the app's deductions, and what was received:
   - *Paid*: within ₹1 of the expected amount;
   - *Paid less* or *Paid more*, with the difference;
   - *Not due yet*, or *Not paid* once the app's payout days have passed.
3. *Payouts without a bill* lists order numbers the app paid for that no
   bill has. The order number was probably typed differently.

**Receiving orders automatically (optional).** Settings → Restaurant →
*Receive orders automatically* connects to UrbanPiper, which relays Zomato,
Swiggy and others. It stays off until it is set up (see
`docs/22-online-orders.md`). Once on:

- the PC checks for new orders every 20 seconds and plays a sound;
- new orders appear at the top of Orders with **Accept** and **Reject**;
- Accept tells the app and sends the order to the kitchen;
- **Food ready (tell app)** in the order's menu tells the app the food is
  ready.

Dishes are matched by their short code (the item code in the menu file).
Dishes the app sends that the shop does not have are listed in the order
notes.

## Not included

- E-invoicing (IRN / e-invoice QR) and e-way bills.
- Discounts on GST bills (the app has no bill discount yet).
- UPI or card payment gateways: payments are confirmed by the cashier and
  checked later against statements.
- Splitting one table's bill between guests, merging tables and course
  timing (fire / hold) for kitchen tickets.
- Recipes inside recipes (a sauce made in bulk and used by several dishes),
  yield or trim percentages, and a supplier list. Units are pieces, grams
  and millilitres only.
- Direct Zomato or Swiggy integration. Orders come through an aggregator
  (UrbanPiper), and its connector has been built from its published
  formats. Test it with your account before relying on it.
- Pushing menus or prices to the apps from inside the app: save the menu
  file and upload it.
