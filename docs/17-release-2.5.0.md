# Billing Guru 2.5.0: Release Notes

Release date: 2026-11-29 · Packages: `BillingGuru-2.5.0-windows-x64-2026-11-29.zip`
(Windows) and `BillingGuru-2.5.0-android-2026-11-29.aab` (Google Play)

## Before you upgrade

- No database changes. 2.4.x data and backups work as-is, on Windows and on
  Android.
- Windows: install as before (unzip and replace the program folder). The
  existing license stays active; no re-activation is needed.

## What's new

### Billing Guru for Android (Google Play)

- The same app, built from the same code, now runs on Android phones and
  tablets.
- Sold as a paid app on Google Play, so there is no license key or license
  screen on Android.
- Everything stays on the device. The Android app does not use the internet.
- On phones, the menu moves to a bottom bar. Modules that don't fit are under
  **More**, together with the user menu (change password, log out).
- **Save backup as** and **Export CSV** open the Android share sheet, so you
  can send the file to Google Drive, Files, e-mail or WhatsApp.
- Backups: one is made every day when the app starts and when you leave it
  (at most every 30 minutes), in the app's own storage. Share a copy off the
  device regularly.
- Expense attachments open through the share sheet in a viewer app.
- The camera (for barcode scanning) is optional, so the app also installs on
  devices without one.

### Phone and tablet layouts, accessibility

- **PoS on phones:** products and categories use the full screen; a
  **View cart · total** bar at the bottom opens the cart (customer, totals,
  Checkout). Tablets keep the side-by-side cart.
- Categories (PoS, Products, Inventory) become a scrolling row of chips on
  phones.
- Customers: on phones the list fills the screen and a customer's details
  open as their own page.
- Expenses: totals on top, **Spend by category** in a sheet on phones.
- Inventory: stock level shown under each item on phones; **Low stock only**
  is a labelled chip.
- Works with Android's largest font size: screens scroll instead of cutting
  off text, and controls stack instead of overlapping.
- All controls meet the 48 dp touch-target and labelling guidelines.
- Sign-in: "Enter your username." disappears as soon as you type.

### Windows

- **Reports** screen fixed: it did not display (shared bug, also on
  Android).
- Sign-in message fix as above. Otherwise unchanged: the phone layouts only
  apply to narrow windows or very large text.

## Technical

- `mobile_scanner` 5.2.3 → 7.5.0. The old ML Kit and CameraX native
  libraries were not 16 KB page-aligned, which Google Play requires for
  apps targeting Android 15+.
- New dependency `share_plus` (share sheet on Android).
- Android release builds use R8 shrinking and upload native debug symbols.
  The INTERNET permission that plugins add is removed.

## For the vendor

- Publishing steps, the upload key, store listing texts, Data safety answers
  and a privacy policy draft: `docs/18-google-play.md`.
