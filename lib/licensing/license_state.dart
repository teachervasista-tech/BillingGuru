/// Where the license stands right now.
enum LicenseStatus {
  /// Valid and not close to its end date.
  active,

  /// Valid, but the end date is within [kWarnDays].
  expiringSoon,

  /// Past the end date but inside the grace period. Full use, red banner.
  grace,

  /// Grace is over. The app is read-only.
  expired,

  /// No machine file on this computer yet.
  notActivated,

  /// The machine file is missing, damaged, for another computer, or the
  /// license was suspended, banned or deactivated in Keygen.
  invalid,

  /// The computer's date was set back.
  clockTampered,
}

class LicenseState {
  const LicenseState({
    required this.status,
    required this.message,
    this.errorCode,
    this.licenseName,
    this.hasStoredKey = false,
  });

  final LicenseStatus status;

  /// User-facing explanation.
  final String message;

  /// Short machine-readable reason, shown small for support calls.
  final String? errorCode;

  /// The license's name in Keygen (usually the shop name).
  final String? licenseName;

  /// True when a license key is saved, so the app can renew online.
  final bool hasStoredKey;

  /// Creating, editing and deleting records is allowed.
  bool get fullAccess =>
      status == LicenseStatus.active ||
      status == LicenseStatus.expiringSoon ||
      status == LicenseStatus.grace;

  /// The app opens, but only for viewing.
  bool get readOnly => status == LicenseStatus.expired;

  bool get showRenewalBanner =>
      status == LicenseStatus.expiringSoon ||
      status == LicenseStatus.grace ||
      readOnly;

  @override
  bool operator ==(Object other) =>
      other is LicenseState &&
      other.status == status &&
      other.message == message &&
      other.errorCode == errorCode &&
      other.licenseName == licenseName &&
      other.hasStoredKey == hasStoredKey;

  @override
  int get hashCode => Object.hash(
    status,
    message,
    errorCode,
    licenseName,
    hasStoredKey,
  );
}
