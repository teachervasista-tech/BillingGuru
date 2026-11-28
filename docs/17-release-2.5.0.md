# Billing Guru 2.5.0: Release Notes

Release date: 2026-11-28 · Packages: `BillingGuru-2.5.0-windows-x64-2026-11-28.zip`
(Windows) and `app-release.aab` (Google Play)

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

### Windows

- No changes in behaviour.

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
