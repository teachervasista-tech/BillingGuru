# Billing Guru 2.4.0 — Release Notes

Release date: 2026-11-28 · Package: `BillingGuru-2.4.0-windows-x64-2026-11-28.zip`

## Before you upgrade

- No database changes to your business data. 2.3.x data and backups work as-is.
- Install the same way as 2.3.0: unzip and replace the previous program folder.
- **Every PC must be activated again after upgrading.** The license format
  and the Machine ID have changed. Have the shop's Keygen license key ready
  (or a machine file for a PC without internet) before upgrading a shop
  that is open.

## What's new

### Licensing with Keygen.sh

- **Activate online:** type the license key on the license screen and press
  **Activate online**. Billing Guru registers this PC with Keygen and saves
  a license file that works on this PC only.
- **Activate offline:** send the Machine ID shown on the license screen to
  support. You get a machine file (`.lic`). Import it with **Import machine
  file** and type the license key.
- **Renewals arrive automatically:** while the PC is online, Billing Guru
  checks with Keygen every 6 hours. **Check for renewal now** does it at
  once. An offline PC gets a renewal through a new machine file.
- **Suspended or moved licenses lock the app** at the next online check.
- Copying Billing Guru or its license to another PC does not work: the
  license file only opens on the PC it was made for.
- Setting the PC's date back is detected and shows "Date and time problem".
- As before: a yellow banner 30 days before the end date, full use for 15
  days after it (red banner), then read-only until renewed.

### Smaller package

- Unused sample images were removed from the program. The download is
  about 1.9 MB smaller.

## For the vendor

- Licenses are created, renewed, extended, suspended and moved with
  `scripts/keygen_admin.ps1` or the Keygen dashboard. See
  `docs/licensing-keygen.md`.
