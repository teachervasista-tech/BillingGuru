/// Google Drive backup (Android, phone-only shops).
///
/// [webClientId] is the client ID of the **Web application** OAuth client in
/// the Katha Pustakam Google Cloud project (APIs & Services → Credentials).
/// It is not a secret: it only names the project. Sign-in also needs Android
/// OAuth clients for the package name and the SHA-1 of both the upload key
/// and the Play app signing key. See docs/20-google-drive-backup.md.
///
/// While this is empty the Google Drive card is hidden and nothing is sent.
abstract final class GoogleDriveConfig {
  static const webClientId = '';

  /// Only files this app created are visible to it: not the rest of the
  /// user's Drive. Non-sensitive scope, so no Google security review.
  static const scope = 'https://www.googleapis.com/auth/drive.file';

  static bool get isConfigured => webClientId.isNotEmpty;
}
