import 'package:license_core/license_core.dart';

/// Thrown by data services when the license has ended and the app is
/// read-only. [toString] is the user-facing message so existing
/// `'$error'` snackbars show something sensible.
class LicenseReadOnlyException implements Exception {
  const LicenseReadOnlyException();

  @override
  String toString() =>
      'Your license has ended, so Billing Guru is read-only. '
      'Renew the license to create or change records.';
}

/// Data-layer backstop for read-only mode, so nothing slips past the UI.
///
/// [service] is set once in `main()`. When it is null (web, unit tests)
/// every write is allowed.
abstract final class LicenseGuard {
  static LicenseService? service;

  /// True when creating, editing and deleting records is allowed.
  static bool get canEdit {
    final s = service;
    if (s == null) return true;
    return s.state?.fullAccess ?? false;
  }

  /// Call at the top of every create/edit/delete method.
  static void ensureCanEdit() {
    if (!canEdit) throw const LicenseReadOnlyException();
  }
}
