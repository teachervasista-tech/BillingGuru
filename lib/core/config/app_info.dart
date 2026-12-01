/// Application identity, shown in Settings and written into backups.
class AppInfo {
  const AppInfo._();

  static const name = 'Katha Pustakam';
  static const version = '2.6.0';

  /// Names the app shipped under before, so their backups still restore.
  static const previousNames = ['Billing Guru'];

  static bool isOwnName(Object? value) =>
      value == name || previousNames.contains(value);
}
