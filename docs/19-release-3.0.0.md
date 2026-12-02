# Katha Pustakam 3.0.0: Release Notes

Release date: 2026-12-02 · Packages:
`BillingGuru-3.0.0-windows-x64-2026-12-02.zip`,
`KathaPustakam-3.0.0-windows-x64-setup-2026-12-02.exe` (Windows) and
`BillingGuru-3.0.0-android-2026-12-02.aab` (Google Play)

## Before you upgrade

- **Database update (v9).** It runs by itself the first time 3.0.0 starts.
  Make a backup first (Settings → Data → Back up now). Backups from 2.x
  restore into 3.0.0; a 3.0.0 backup cannot be restored into 2.x.
- **Update the PC and the phones together.** A phone on 3.0.0 needs the PC on
  3.0.0.
- Windows: the license stays active; no re-activation is needed.
- Android: the app now asks for network access (for the shop PC, and for
  Google Drive backup if the owner connects it). The Google Play listing's
  Data safety answers change; see [Google Play](./18-google-play.md) and
  [Google Drive backup](./20-google-drive-backup.md).

## What's new

### Bill on phones, keep everything on the PC

The shop PC is now the one place where all data lives. Android phones pair
with it and work as extra tills:

- **Pair with a QR code.** On the PC open **Settings → Phone pairing**. Scan
  the code with a phone's camera: it opens Katha Pustakam on Google Play.
  After installing, the app pairs by itself (or tap **Pair with your PC** and
  scan the code again).
- **Same sign-in.** The phone gets the PC's users, so everyone signs in with
  the user ID and password they already use on the PC. Users are still
  managed on the PC only.
- **Same products and prices.** Products, categories, prices and stock come
  from the PC and stay up to date.
- **Phone sales reach the PC within seconds**: sales, returns, voids, new or
  edited products, stock adjustments and customers. The PC's Sales history,
  stock and reports include them straight away.
- **Keeps working without the PC.** If the phone leaves the Wi-Fi or the PC is
  off, billing carries on; changes wait on the phone and are sent when the
  connection is back.
- **Each phone numbers its own invoices**: the first phone `M1-INV-…`, the
  second `M2-INV-…`, so numbers never clash with the PC's `INV-…`.
- Settings → **Phone pairing** (PC) lists the paired phones, when they were
  last connected, and **Unpair**. Settings → **Sync** (phone) shows what is
  waiting to be sent, **Sync now**, and anything the PC refused (for example
  a short code already used by another product), with **Try again**.
- A phone that already has data from before pairing sends it to the PC once
  when it pairs (sales history and products new to the PC).

How it works and what to check if a phone does not connect:
[Phone sync](./phone-sync.md).

### Google Drive backup for phones used on their own

A phone without a shop PC can copy its daily backup to the owner's own
Google Drive: **Settings → Data → Google Drive backup → Connect Google
Drive**. The last 30 days are kept in a "Katha Pustakam backups" folder;
**Restore from Drive** brings the data back on a new phone. Backups made
offline go up the next time there is internet. Details and the one-time
Google Cloud setup: [Google Drive backup](./20-google-drive-backup.md).

### Guided setup on a new phone

A phone that is set up on its own (not paired with a PC) now walks the owner
through five steps: admin account → business details (as in Settings →
Business, without Regional) → tax (switch on to enter the rate) → logo and a
short description → receipt printer. Nothing is saved until **Create
account** on the last step. The logo is also used as the receipt logo.

### Simpler screens (PC and phones)

- **Home** shows the shop's logo, name and description instead of the fixed
  picture and text; change them in Settings → Business → Home screen.
- The copyright line is shown on Home only.
- No page heading above the search box, and search boxes are narrower and
  shorter.
- **Add product**, **Add expense** and **Add customer** sit just below the
  search box instead of floating at the bottom right.
- **PoS:** each product shows its picture, name, available stock, price and
  Add; code and category are gone. On phones the cart closes when you go to
  payment or print, so the PoS screen is ready for the next customer.
- **PoS on a phone held sideways:** products use the full width; **View
  cart** at the bottom opens the cart with the items on the left and the
  totals and Checkout on the right.
- **Products** shows name, stock and price only. **Inventory** no longer
  shows the barcode. Barcodes are still used in search and when adding or
  editing a product.
- Settings → **Product categories** looks like Expense categories; the move
  up/down buttons are gone.
- **Sales** is a table: Invoice, Date, Amount (customer and payment are in
  the sale's details). On phones the row has View only; Reprint is in the
  sale's details.
- **Reports** page removed. The same report cards stay on the Dashboard.
- Settings → **Modules** tab removed. Modules keep the on/off state they had.
- **Phones held sideways:** the menu and Settings tabs show icons only; touch
  and hold an icon for its name.
- **Add expense** on phones: **Take photo** photographs the receipt.
- Backup files are now named `katha-pustakam-…zip`. Older `billing-guru-…`
  backups still restore and are cleaned up as usual.

### Limits of this version

- Phones and the PC must be on the same Wi-Fi/network. Sync over the internet
  (from home, another branch) is not included.
- Product pictures stay on the device that has them.
- Expenses are not synced; customers go to the PC but not back to phones.
- Phones show their own sales, not the PC's.
- One PC per shop.

## Technical

- Schema v9: `sync_meta` (shop id, data generation, change counter),
  `sync_rev` + triggers on `users`, `product_categories`, `products`,
  `sync_tombstones`, `sales.device_id`, `paired_devices`, `sync_applied`,
  `sync_outbox`.
- PC: HTTP API on TCP 47321 (`dart:io`), UDP 47322 for discovery. Bodies are
  AES-256-GCM encrypted; the pairing key is derived (HKDF) from the one-time
  code in the QR, then each phone gets its own key.
- Phone changes are recorded in `sync_outbox` in the same transaction as the
  change and applied on the PC exactly once. Stock only moves by +/−
  amounts, so sales from several tills add up.
- Restoring a backup on the PC starts a new data generation; phones then send
  their last 30 days again (the PC skips what it already has) and reload.
- Android: INTERNET and ACCESS_NETWORK_STATE permissions are back, with a
  network security config allowing plain HTTP to the PC's LAN address (bodies
  are encrypted by the app). ML Kit's telemetry upload service is removed
  from the manifest.
- Windows installer: an "all users" install adds a firewall rule for private
  networks; a per-user install shows Windows' "Allow access" prompt on first
  start.
- Google Drive backup: Drive v3 REST with the `drive.file` scope, sign-in
  through `google_sign_in` 7. Needs the OAuth clients described in
  [Google Drive backup](./20-google-drive-backup.md); hidden until
  `GoogleDriveConfig.webClientId` is set.
- Home logo: `branding/company_logo` in the app's files (part of backups);
  description: setting `business.description`.
- New packages: `qr_flutter`, `play_install_referrer`, `google_sign_in`,
  `google_sign_in_platform_interface`, `image_picker`.
