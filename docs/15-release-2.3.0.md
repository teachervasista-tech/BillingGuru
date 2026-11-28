# Billing Guru 2.3.0 — Release Notes

Release date: 2026-11-28 · Package: `BillingGuru-2.3.0-windows-x64-2026-11-28.zip`

## Before you upgrade

- No database changes to your business data. 2.2.x data and backups work as-is.
- Install the same way as 2.2.0: unzip and replace the previous program folder.
- **This version needs a license.** On first start Billing Guru shows the
  license screen with this computer's **Machine ID**. Send the Machine ID to
  support and import the license file you receive. Have the license file
  ready before upgrading a shop that is open.

## What's new

### Offline licensing

- Billing Guru checks its license on this computer. No internet connection
  is needed.
- **Not activated, invalid license, or system clock moved back:** only the
  license screen is shown until a valid license is imported.
- **License ending soon:** a yellow banner shows how many days are left, with
  a **RENEW / IMPORT** button. It appears 30 days before the end date.
- **License ended:** a red banner is shown. For 15 days (grace period) the app
  keeps working normally. After that Billing Guru becomes **read-only**: you
  can still open and view sales, products, customers, stock and expenses, but
  you cannot create, change or delete records until the license is renewed.
- While read-only, recurring expenses are not created. They catch up
  automatically after renewal.
- Support contact details are shown on the license screen.
