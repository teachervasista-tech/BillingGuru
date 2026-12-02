import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';

import '../config/google_drive_config.dart';

/// Thrown when Drive access can't be had without the user signing in again.
class DriveSignInRequired implements Exception {
  const DriveSignInRequired();

  @override
  String toString() =>
      'Google Drive needs you to sign in again (Settings → Data → '
      'Google Drive backup).';
}

/// Google account access for Drive backups.
abstract class GoogleDriveAuth {
  /// Whether this build and device can use Google Drive at all.
  bool get isAvailable;

  /// Interactive: picks an account and grants Drive access. Returns the
  /// account's e-mail address.
  Future<String> signIn();

  /// Silent: an access token for [email], or null if the user must sign in
  /// again (access revoked, account removed from the phone…).
  Future<String?> accessToken(String email);

  /// Drops a cached token that Drive rejected.
  Future<void> invalidate(String token);

  /// Revokes Drive access for this app and signs out.
  Future<void> signOut();
}

/// Android implementation using google_sign_in (Credential Manager +
/// Authorization API).
class GoogleSignInDriveAuth implements GoogleDriveAuth {
  Future<void>? _initialized;

  static const _scopes = [GoogleDriveConfig.scope];

  Future<void> _ready() => _initialized ??= GoogleSignIn.instance.initialize(
    serverClientId: GoogleDriveConfig.webClientId,
  );

  @override
  bool get isAvailable =>
      GoogleDriveConfig.isConfigured &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<String> signIn() async {
    await _ready();
    final account = await GoogleSignIn.instance.authenticate(
      scopeHint: _scopes,
    );
    await account.authorizationClient.authorizeScopes(_scopes);
    return account.email;
  }

  @override
  Future<String?> accessToken(String email) async {
    await _ready();
    // The public API only offers this per signed-in account object, which
    // does not survive an app restart; the platform call takes the e-mail.
    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: _scopes,
              userId: null,
              email: email,
              promptIfUnauthorized: false,
            ),
          ),
        );
    return tokens?.accessToken;
  }

  @override
  Future<void> invalidate(String token) async {
    await _ready();
    await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(
      accessToken: token,
    );
  }

  @override
  Future<void> signOut() async {
    await _ready();
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (_) {
      // Revoking can fail offline; signing out locally still matters.
      await GoogleSignIn.instance.signOut();
    }
  }
}
