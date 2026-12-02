# Google Drive backup (Android)

Since 3.0.0 a phone that is used on its own (no shop PC) can copy its
automatic backup to the shop owner's own Google Drive. If the phone is lost
or broken, the owner installs Katha Pustakam on a new phone, connects the
same Google account and restores.

## For the shop owner

1. **Settings → Data → Google Drive backup → Connect Google Drive.**
2. Pick the Google account and allow access. The app can only see the files
   it creates, not the rest of your Drive.
3. That's it. Each daily backup (made when the app starts and when you leave
   it) is copied to the **Katha Pustakam backups** folder in your Drive. The
   last 30 days are kept.

- **No internet?** The backup waits on the phone and goes up the next time
  the app starts or you leave it with a connection. **Back up to Drive now**
  sends it straight away.
- **New phone:** create the admin account, then **Settings → Data → Google
  Drive backup → Connect**, then **Restore from Drive** and pick the newest
  backup. Backups from another phone are marked "Another device".
- **Two phones, one Google account:** each phone keeps its own files in the
  same folder; one never deletes the other's.
- **Disconnect** stops uploads and removes the app's access. Backups
  already in Drive stay there.
- Only users who may change system settings (admin) can connect, disconnect
  or restore. Anyone can press **Back up to Drive now**.

## One-time developer setup (Google Cloud)

The feature stays hidden until this is done, because sign-in needs an OAuth
client registered for the app.

1. Open <https://console.cloud.google.com/>, create a project (e.g.
   *Katha Pustakam*).
2. **APIs & Services → Library → Google Drive API → Enable.**
3. **Google Auth Platform (OAuth consent screen):**
   - User type **External**. App name *Katha Pustakam*, support e-mail,
     developer contact e-mail, link to the privacy policy.
   - **Data access → Add scope:** `.../auth/drive.file` ("See, edit, create
     and delete only the specific Google Drive files you use with this
     app"). It is a non-sensitive scope, so Google's security assessment is
     not needed.
   - **Publish app** (status *In production*). While it is in *Testing*,
     only the test users you list can sign in.
4. **Clients → Create client → Android**, twice:
   - Package name `com.vasttech.billingguru`.
   - SHA-1 of the **Play app signing key** (Play Console → Test and release
     → App integrity → App signing). This is the key users' installs are
     signed with.
   - Second client: SHA-1 of the **upload key**, for builds you install
     yourself:
     `keytool -list -v -keystore <upload-keystore.jks> -alias upload`.
   - (Optional) a third with the debug key's SHA-1, for `flutter run`:
     `keytool -list -v -keystore %USERPROFILE%\.android\debug.keystore -alias androiddebugkey -storepass android`.
5. **Clients → Create client → Web application** (no URIs needed). Copy its
   **client ID**.
6. Put that ID in `lib/core/config/google_drive_config.dart`:
   `static const webClientId = '1234…apps.googleusercontent.com';`
   It is not a secret. Rebuild the app bundle.

Sign-in errors such as "canceled" right after picking an account, or
`clientConfigurationError`, almost always mean a SHA-1 or the package name
does not match an Android client, or the web client ID is wrong.

## Google Play: Data safety and privacy policy

With Google Drive backup, data leaves the phone (to the user's own Google
Drive, when the user turns it on), so the "No data collected" answer from
2.x/3.0.0 should be revisited. The developer still receives nothing. Check
Play's current guidance (Play Console help: "Provide information for Google
Play's Data safety section"). The cautious answer is:

- Collects data: **Yes**. Shares data: **No**.
- Data types: **Personal info** (names, phone numbers, e-mail: the shop's
  customers and users), **Financial info → Purchase history** (sales),
  **Photos** (product pictures, expense receipts), **Files and docs** (the
  backup file).
- For each: collection is **optional** (only if the user connects Google
  Drive), purpose **App functionality** (backup), **encrypted in transit**
  (HTTPS), and the user can delete it (it is in their own Drive).

Add this to the privacy policy (see [Google Play](./18-google-play.md)):

> **Google Drive backup.** If you connect your Google account in Settings →
> Data, the app copies its backups to a "Katha Pustakam backups" folder in
> *your* Google Drive. The app can only access files it created there. We
> do not receive these backups. Disconnect at any time in the same place;
> you can delete the backups from your Google Drive.

## Technical

- `lib/core/backup/drive_backup_service.dart`: after the local automatic
  backup (`AutoBackupService`) the latest zip is uploaded if it has not been
  yet. Runs on app start, when the app goes to the background, and on
  **Back up now**. One run at a time; never throws, the outcome is in
  `status()`.
- `lib/core/backup/google_drive_api.dart`: Drive v3 REST over `http`:
  folder lookup/create, list, resumable upload (works above 5 MB), download,
  delete. A 401 drops the cached token and retries once.
- `lib/core/backup/google_drive_auth.dart`: `google_sign_in` 7
  (Credential Manager) to pick the account and grant `drive.file`; later
  tokens are fetched silently by the saved e-mail address.
- File name `katha-pustakam-<yyyy-MM-dd>-<device id>.zip`. The device id is
  a random 4-byte id stored in the app's preferences. The upload also
  carries it as the `kpDevice` app property, used for pruning and the
  "This phone" label.
- Preferences: `gdrive_account`, `gdrive_device_id`, `gdrive_folder_id`,
  `gdrive_last_upload_at`, `gdrive_last_upload_name`,
  `gdrive_uploaded_backup_at`, `gdrive_last_error`. They are not part of the
  backup file, so restoring never changes the Drive connection.
- Hidden on desktop, and on Android while `GoogleDriveConfig.webClientId`
  is empty.
