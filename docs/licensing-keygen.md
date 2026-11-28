# Billing Guru licensing with Keygen.sh

Billing Guru checks its license with Keygen.sh. Licensing code lives in
`lib/licensing/` and needs no other project.

## How the protection works

| Threat | What stops it |
|---|---|
| Running the app without a license | Until a valid machine file is on the PC, only the license screen is shown. |
| Copying the program folder or license to another PC | The machine file is encrypted with SHA-256(license key + this PC's Machine ID), and it also states the Machine ID. On another PC it does not open. |
| Editing or forging a license file | Every machine file is signed by Keygen with its Ed25519 **private key**. The app checks the signature with the **public key** compiled into it (`kKeygenPublicKey`). Changing even one character breaks the signature. |
| Licenses from another Keygen account or product | The account ID (and, if set, the product ID) inside the file must match `license_config.dart`. |
| Setting the PC's date back | A signed "last seen" time is kept in three places (app data, `%LOCALAPPDATA%`, the shop's own database). The machine file's issue date is also used as a check. A date earlier than either shows "Date and time problem". |
| Using the app after the license ends | 30 days before the end: yellow banner. Up to 15 days after: red banner, full use (grace). After that: read-only. Every data service refuses create, edit and delete (`LicenseGuard.ensureCanEdit`). |
| Suspended, deleted or moved license | When the PC is online (checked every 6 hours) the app asks Keygen. A suspended, banned or deleted license, or a deactivated machine, locks the app. An old machine file cannot be re-imported to undo it. |

### The private key

Keygen creates the Ed25519 key pair for your account. The **private key never
leaves Keygen**: Keygen uses it to sign every machine file it issues. The app
contains only the public key, so even someone who takes the app apart cannot
make licenses. You do not generate or store a private key yourself. What you
generate is a **license key** for each client (`keygen_admin.ps1 new`, or
**Licenses → New** in the dashboard).

## One-time setup in Keygen

1. **Account ID and public key:** Keygen dashboard → Settings. Put them in
   `lib/licensing/license_config.dart`:
   - `kKeygenAccountId`: the account ID (online activation stays off until this is set)
   - `kKeygenPublicKey`: the **Ed25519** public key (64 hex characters)
2. **Product:** create "Billing Guru". Optionally put its ID in `kKeygenProductId`.
3. **Policy** for the product, for example "Billing Guru – 1 year":

   | Setting | Value | Why |
   |---|---|---|
   | Duration | 31536000 (365 days) | Sets the license end date; **Renew** adds one more duration. |
   | Max machines | 1 | One PC per license. |
   | Floating | off | Same reason. |
   | Strict | on | Validation fails when this PC is not activated. |
   | Authentication strategy | `LICENSE` | Lets the app activate and check out with the license key alone. No admin token is shipped. |
   | Expiration strategy | `RESTRICT_ACCESS` | The default. The app applies its own grace period. |
   | Machine uniqueness | unique per policy (or account) | A PC cannot be added twice. |

4. **Admin token** for the script: Settings → Tokens → new admin token. Keep
   it on your own PC only.

```powershell
$env:KEYGEN_ACCOUNT_ID  = '<account id>'
$env:KEYGEN_ADMIN_TOKEN = '<admin token>'
$env:KEYGEN_POLICY_ID   = '<policy id>'
```

## Day-to-day management (`scripts/keygen_admin.ps1`)

| Task | Command | What the client sees |
|---|---|---|
| Generate a license key | `.\scripts\keygen_admin.ps1 new -Name "Shop name"` | Enters the key → **Activate online**. |
| Fixed end date | `... new -Name "Shop" -Expiry 2027-12-31` | |
| See status and machines | `... show -License <id or key>` | |
| Extend by one period | `... renew -License <id or key>` | Online: updated within 6 hours, or at once with **Check for renewal now**. |
| Set any end date | `... extend -License <key> -Expiry 2028-03-31` | Same as renew. |
| Lock a client | `... suspend -License <key>` | Locked at the next online check. |
| Unlock | `... reinstate -License <key>` | Restored at the next online check. |
| Move to a new PC | `... release -License <key>`, then the client activates on the new PC | Old PC locks at its next online check. |
| PC without internet | `... offline -License <key> -MachineId <Machine ID> -Days 365` | Imports the `.lic` with **Import machine file** and types the license key. |

All of this can also be done in the Keygen dashboard. For an offline file
made there: open the machine → **Check out**, turn **Encrypt** on, and
include **license**.

### Offline clients and renewal

An offline PC only learns about a renewal through a new machine file. After
`renew` or `extend`, run `offline` again for that PC and send the new `.lic`.
The app uses the earlier of the license end date and the machine file's own
end date. Choose `-Days` so the file lasts at least as long as the license.
A suspension only reaches an offline PC through its file expiring, so keep
`-Days` short for clients you are unsure of.

## Notes and limits

- **Machine ID:** SHA-256 of `kFingerprintSalt` and Windows' `MachineGuid`.
  Never change `kFingerprintSalt` after release, or every PC needs activating
  again. Reinstalling Windows changes the Machine ID, so `release` and
  activate again.
- **Web build:** the license check is skipped on web (`kIsWeb` in
  `main.dart`). Do not publish a web build to clients.
- **Android/iOS:** no OS machine ID is readable, so a random ID kept in the
  app's data is used. This is weaker than on Windows.
- **Hardening the build:** compile with
  `flutter build windows --release --obfuscate --split-debug-info=build\symbols`
  so the licensing code is harder to find and patch. Keep `build\symbols` to
  read crash reports. No offline check can stop a determined cracker who
  patches the exe; the aim is that copying the app or editing a file is not
  enough.
- **Billing Guru 2.3.0** used an older license format and a different
  Machine ID. Any PC licensed under 2.3.0 has to be activated once more with
  its Keygen license key after upgrading.
