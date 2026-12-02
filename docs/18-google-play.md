# Publishing Katha Pustakam on Google Play

One code base builds both the Windows desktop app and the Android app on
Google Play. This page covers the Android/Play side.

## How the two builds differ

| | Desktop (Windows/macOS/Linux) | Google Play (Android) |
|---|---|---|
| How it is paid for | Keygen license key, license screen | Paid app on Play, no license screen |
| Network | Keygen activation and renewal checks; serves paired phones on the shop network (3.0.0) | To the shop PC on the local network, after pairing (3.0.0); to the owner's own Google Drive, if connected (3.0.0) |
| Automatic backup | When the app starts and when the window closes, to any folder | When the app starts and when you leave it (at most every 30 min), in the app's own folder; copied to Google Drive if connected ([Google Drive backup](./20-google-drive-backup.md)) |
| "Save backup as", CSV export | "Save as" dialog | Android share sheet (Drive, Files, e-mail…) |
| Opening an expense attachment | Default program | Share sheet → a viewer app |
| Navigation | Side rail | Side rail on tablets; bottom bar + "More" under 600 px wide |

All of this is decided in `lib/core/config/app_platform.dart`. Desktop
behaviour is unchanged.

**Why no Keygen on Android:** Google Play's payments policy does not allow
unlocking an app with a license key bought outside Play. The Play build is
paid up front instead, and Play handles the purchase. Do not re-enable
`createLicenseService` on Android unless it is replaced by Google Play
Billing.

## One-time setup

### 1. Create the upload key

Play App Signing holds the real signing key. You sign uploads with an
*upload key* that stays on your PC. Create it once and **back it up**
(keystore file and passwords). If it is lost, Play support can reset it,
but that takes days.

```powershell
keytool -genkey -v -keystore C:\Users\<you>\upload-keystore.jks `
  -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

`keytool` is in Android Studio's bundled JDK
(`C:\Program Files\Android\Android Studio\jbr\bin`).

Then put the details in `android/key.properties`. Git ignores this file, so
never commit it:

```properties
storePassword=<store password>
keyPassword=<key password>
keyAlias=upload
storeFile=C:/Users/<you>/upload-keystore.jks
```

If the keystore is missing, the build prints
`WARNING: upload keystore not found` and signs with the debug key. Play
refuses such bundles.

### 2. Play Console

1. Create the app: name **Katha Pustakam**, type *App*, **Paid**. On Play, a
   paid app can never be made free later without a new listing, and a free
   app can't be made paid.
2. Set the price under *Monetize → Products → App pricing*. Selling paid
   apps needs a payments profile with tax details.
3. Package name: `com.vasttech.billingguru`. It cannot be changed after the
   first upload.

## Building a release

1. Bump `version:` in `pubspec.yaml` **and** `AppInfo.version` in
   `lib/core/config/app_info.dart`. The number after `+` is the Android
   version code, and it must go up with every upload.
2. Build:

   ```powershell
   flutter build appbundle --release
   ```

   Output: `build\app\outputs\bundle\release\app-release.aab`.
3. Upload it to *Testing → Internal testing* first, install it from Play on
   a phone and a tablet, then promote it to *Production*.

The Windows package is built exactly as before
(`flutter build windows --release`).

## Store listing answers

### App content

- **Privacy policy:** required, because the app requests the camera. Use
  the text below, hosted at any public URL.
- **Ads:** No ads.
- **App access:** All functionality is available after creating the first
  user on the device. Give reviewers the default admin login, or the steps
  to create one.
- **Target audience:** 18+ (business tool).
- **Content rating:** questionnaire category *Utility / Productivity*; answer
  "No" to all content questions.
- **Data safety:**
  - **Changed by Google Drive backup (3.0.0):** backups can now go to the
    user's own Google Drive, so review the answers below against
    [Google Drive backup → Data safety](./20-google-drive-backup.md#google-play-data-safety-and-privacy-policy).
  - Before Google Drive backup the answer was: does the app collect or share
    user data? **No.** Data stays on the device, or, if the shop pairs the phone with
    its own PC, goes to that PC over the shop's local network, encrypted
    (AES-256-GCM). Play's definitions do not count a transfer to the user's
    own device as "collection" or "sharing": nothing is sent to the
    developer or any third party, and there is no server of ours.
  - The app requests INTERNET (since 3.0.0) for that local connection only.
    ML Kit's telemetry upload service is removed from the manifest, so the
    barcode scanner sends nothing.
  - If asked "Is data encrypted in transit?": **Yes**.
  - The camera is used only on the device to read barcodes. Images are not
    stored or sent.
  - Data is backed up by Android's own Google backup if the user has it
    turned on. That is Android's backup, not data collected by the app.
- **Financial features declaration:** none of the listed financial
  services. Katha Pustakam is point-of-sale bookkeeping and does not move
  money.

### Short description (80 characters max)

> Point-of-sale billing, stock, expenses and reports for small shops. Offline.

### Full description (draft)

> Katha Pustakam is a point-of-sale and billing app for small shops,
> restaurants and retailers. It works fully offline: your data stays on
> your device.
>
> • Fast billing with barcode scanning and receipt printing
> • Products, categories and stock with low-stock alerts
> • Customers and sales history with returns
> • Expenses with categories, budgets and receipt photos
> • Daily sales, top products, payment methods and profit & loss reports
> • Several users with roles and passwords
> • Automatic daily backups, copied to your own Google Drive if you connect it
> • Export reports to CSV for Excel
>
> One purchase, no subscription, no ads. The same Katha Pustakam is available
> for Windows PCs.

### Graphics needed

- App icon 512×512 PNG (from `assets/icons/app_icon.png`, scaled).
- Feature graphic 1024×500.
- At least 2 phone screenshots. Add 7" and 10" tablet screenshots too:
  the PoS screen is at its best on a tablet.

## Privacy policy (draft)

> **Katha Pustakam: Privacy Policy**
>
> Katha Pustakam stores all information you enter (products, sales,
> customers, expenses, images and settings) only on your device. We
> (Vasista Technologies) do not collect, receive, sell or share any
> personal or business data.
>
> **Camera.** The camera is used only to scan barcodes while you are
> billing. Camera images are processed on the device and are not saved or
> sent anywhere.
>
> **Backups.** Backups are written to the app's storage on your device. If
> you choose to share a backup or export (for example to Google Drive or
> e-mail), it goes only where you send it. Android may include app data in
> your device's Google backup if you have turned that on in Android
> settings.
>
> **Google Drive backup.** If you connect your Google account in Settings →
> Data, the app copies its backups to a "Katha Pustakam backups" folder in
> *your* Google Drive. The app can only access files it created there. We
> do not receive these backups. Disconnect at any time in the same place;
> you can delete the backups from your Google Drive.
>
> **Contact.** Questions: <support e-mail>.
>
> Last updated: <date>.

## Checklist before each Play release

- [ ] `flutter analyze` and `flutter test` pass
- [ ] Version name and version code bumped (`pubspec.yaml`, `app_info.dart`)
- [ ] `flutter build appbundle --release` prints no upload-keystore warning
- [ ] Tested from the internal testing track on a phone and a tablet:
      login, billing, barcode scan, receipt print, backup → share, restore,
      Google Drive connect → back up → restore from Drive
- [ ] `GoogleDriveConfig.webClientId` is set (otherwise the Drive card is
      hidden)
- [ ] Release notes entered in Play Console
