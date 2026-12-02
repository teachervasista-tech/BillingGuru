# Phone sync (PC as hub)

Since 3.0.0, Android phones can bill into the shop PC. The PC holds all the
data; phones are extra tills that keep a working copy.

## Setting up

1. Install or update Katha Pustakam 3.0.0 on the PC and leave it open.
2. Connect the phone to the **same Wi-Fi** as the PC (or the same router, if
   the PC is wired).
3. On the PC: **Settings → Phone pairing** (admin or installer). A QR code is
   shown, valid for 10 minutes and for one phone.
4. Scan it with the phone's camera. It opens Katha Pustakam on Google Play.
   Install it.
5. Open the app. It pairs by itself using the details passed on by Google
   Play. If it shows the "Create your admin account" screen instead, tap
   **Pair with your PC instead** and scan the QR again. (Phones that already
   have the app: Settings → **Sync** → **Pair with your PC**.)
6. Sign in with your usual user ID and password from the PC.

For each extra phone, press **New code** on the PC and repeat.

## Day to day

- Sales, returns, voids, product changes, stock adjustments and customers
  made on a phone reach the PC within about 10 seconds. PC screens refresh by
  themselves.
- Users, products, categories, prices and stock from the PC reach the phones
  the same way.
- Without a connection the phone keeps working. Settings → Sync shows how
  many changes are waiting; they are sent as soon as the PC is reachable.
- Stock is shared: a sale on any till takes stock off the PC's count. If two
  tills sell the last unit at the same time, both sales are kept and the PC's
  stock shows below zero, so you can see it and correct it.

## When a phone does not connect

| Symptom | Check |
|---|---|
| "Could not reach the PC" when pairing | Same Wi-Fi? Katha Pustakam open on the PC? Guest Wi-Fi networks often block devices from seeing each other. Use the main network. |
| Pairing worked once, now "PC not reachable" | The PC may have a new address; the phone looks for it automatically. Make sure the PC app is open. On the PC, Settings → Phone pairing shows its address. |
| Windows asked "Allow access?" and it was closed | Windows Security → Firewall → Allow an app → tick **Katha Pustakam** (billing_guru.exe) for **Private** networks. Also check that the Wi-Fi is set as a Private network in Windows. |
| "The pairing code has expired" | Press **Show a new code** / **New code** on the PC and scan again. |
| "The PC no longer accepts this phone" | It was unpaired on the PC. Pair it again. |
| Settings → Sync lists items "Not accepted by the PC" | Read the reason (for example a short code already used by another product), fix it on the PC, then **Try again**. |
| "Could not open port 47321" on the PC | Katha Pustakam is already running (check the tray/taskbar), or another program uses the port. |

## How it works (technical)

- **PC API** (`lib/core/sync/sync_server.dart`): `dart:io` HTTP on TCP
  **47321**, all IPv4 interfaces. `GET /v1/ping`, `POST /v1/pair`,
  `POST /v1/sync` (push and pull in one round trip). UDP **47322** answers
  `KP?<shopId>` broadcasts with `KP!<shopId>:<port>`.
- **Encryption** (`sync_crypto.dart`): AES-256-GCM for every pair/sync body,
  with the purpose and device bound in as associated data. The pairing key is
  HKDF-SHA256 of the QR's one-time code (salted with the shop id). The code
  never travels over the network. Each phone then gets its own random 256-bit
  key; unpairing on the PC revokes it.
- **QR** (`sync_pairing.dart`): a Google Play link,
  `https://play.google.com/store/apps/details?id=com.vasttech.billingguru&referrer=kp%3D1%26h%3D<ip>:47321%26s%3D<shop>%26c%3D<code>`.
  The app reads `referrer` from Play's install referrer on first start, or
  from an in-app scan.
- **Phone → PC** (`sync_outbox.dart`, `sync_ingest.dart`): services record a
  `SyncChange` (rows to insert/upsert, +/− deltas, a few column sets) in
  `sync_outbox` inside the same transaction. The PC applies each change in
  one transaction, refuses tables and columns outside `SyncWhitelist`, never
  copies a stock count (deltas only), stamps `sales.device_id`, and records
  the change id in `sync_applied`, so a retried push is skipped.
- **PC → phone** (`sync_catalog.dart`): triggers stamp `sync_rev` on users,
  product categories and products from a counter in `sync_meta`; deleted
  categories leave tombstones. Phones pull rows with `sync_rev > since`. A
  local row that clashes on a unique name gives way to the PC's. After a pull,
  stock deltas of still-unsent phone changes are applied again, so the phone
  shows the true remaining stock.
- **Restore**: restoring a backup on the PC sets a new `generation`. Phones
  that see a new generation queue their last 30 days of sent changes again
  and pull everything.
- **Pairing state** on the phone is in SharedPreferences
  (`sync_pairing_v1`), not in the database, so backups never carry it to
  another device.
