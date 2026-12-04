import '../../../core/config/app_platform.dart';
import '../../../core/database/row_reader.dart';

/// Things that can be restricted per role.
enum Permission {
  /// The Settings screen itself (which tabs show depends on the others).
  openSettings,

  /// Settings → Business, Payment options, and the receipt logo on the
  /// Printer tab; on the Data tab, restore and choosing the backup folder.
  configureSystem,

  /// Settings → Modules: turn whole screens and the payment screen on or
  /// off. Installer only, also on phones where the admin sets the system up.
  configureModules,

  /// Settings → Printer: bill receipt template and printer size.
  configureReceipt,

  /// Settings → Data: see backup status and run a backup now.
  backupData,

  /// Settings → Tax (default tax rate).
  manageTax,

  /// Settings → Users: create and manage Admin / Seller accounts.
  manageUsers,

  /// Settings → Product categories and Expense categories.
  manageCategories,

  /// Day-to-day screens: Dashboard, PoS, Products, Customers, Sales,
  /// Inventory.
  operate,
  manageExpenses,

  /// Reports module and the profit & loss / budget cards.
  viewReports,

  /// Add, edit, (de)activate products and adjust stock.
  manageProducts,

  /// Void sales and return items.
  voidSales,
}

enum UserRole {
  /// Built-in account that sets the system up; no shop operations.
  installer('Installer', [
    Permission.openSettings,
    Permission.configureSystem,
    Permission.configureModules,
    Permission.configureReceipt,
    Permission.backupData,
    Permission.manageTax,
    Permission.manageUsers,
  ]),
  admin('Admin', [
    Permission.openSettings,
    Permission.configureReceipt,
    Permission.backupData,
    Permission.manageTax,
    Permission.manageUsers,
    Permission.manageCategories,
    Permission.operate,
    Permission.manageExpenses,
    Permission.viewReports,
    Permission.manageProducts,
    Permission.voidSales,
  ]),
  seller('Seller', [
    Permission.openSettings,
    Permission.configureReceipt,
    Permission.operate,
  ]);

  const UserRole(this.label, this.permissions);

  final String label;
  final List<Permission> permissions;

  /// Roles that can be given to accounts created in Settings → Users.
  static const assignable = [UserRole.admin, UserRole.seller];

  static UserRole parse(String value) => UserRole.values.firstWhere(
    (r) => r.name == value,
    orElse: () => UserRole.seller,
  );
}

class AppUser {
  const AppUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    required this.createdAt,
    this.isActive = true,
    this.lastLoginAt,
    this.mustChangePassword = false,
    this.firstName,
    this.lastName,
    this.email,
    this.phone,
  });

  final String id;
  final String username;
  final String displayName;
  final UserRole role;
  final bool isActive;
  final DateTime createdAt;
  final DateTime? lastLoginAt;

  /// Set for the built-in installer until its default password is changed.
  final bool mustChangePassword;

  /// Profile details, captured when the first admin registers.
  final String? firstName;
  final String? lastName;
  final String? email;
  final String? phone;

  bool get isAdmin => role == UserRole.admin;
  bool get isInstaller => role == UserRole.installer;

  bool can(Permission permission) {
    // Phones and tablets (Play Store build): one account per device, the
    // admin registered at first run. There is no installer on site, so the
    // admin sets the system up, and there are no other accounts to manage.
    if (isAdmin && AppPlatform.isMobile) {
      if (permission == Permission.configureSystem) return true;
      if (permission == Permission.manageUsers) return false;
    }
    return role.permissions.contains(permission);
  }

  AppUser copyWith({bool? mustChangePassword}) => AppUser(
    id: id,
    username: username,
    displayName: displayName,
    role: role,
    createdAt: createdAt,
    isActive: isActive,
    lastLoginAt: lastLoginAt,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    firstName: firstName,
    lastName: lastName,
    email: email,
    phone: phone,
  );

  factory AppUser.fromMap(Map<String, Object?> map) => AppUser(
    id: map.stringOf('id'),
    username: map.stringOf('username'),
    displayName: map.stringOf('display_name'),
    role: UserRole.parse(map.stringOf('role')),
    isActive: map.boolOf('is_active', true),
    createdAt: map.dateOf('created_at'),
    lastLoginAt: map.dateOrNull('last_login_at'),
    mustChangePassword: map.boolOf('must_change_password'),
    firstName: map.stringOrNull('first_name'),
    lastName: map.stringOrNull('last_name'),
    email: map.stringOrNull('email'),
    phone: map.stringOrNull('phone'),
  );
}
