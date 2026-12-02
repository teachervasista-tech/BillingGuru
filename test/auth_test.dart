import 'package:billing_guru/app/app.dart';
import 'package:billing_guru/app/modules.dart';
import 'package:billing_guru/core/config/app_features.dart';
import 'package:billing_guru/core/database/app_database.dart';
import 'package:billing_guru/core/database/migrations.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/core/tax/tax_rate_provider.dart';
import 'package:billing_guru/features/auth/data/user_service.dart';
import 'package:billing_guru/features/auth/presentation/auth_providers.dart';
import 'package:billing_guru/features/checkout/data/repositories/checkout_repository.dart';
import 'package:billing_guru/features/checkout/domain/payment.dart';
import 'package:billing_guru/features/checkout/domain/sale.dart';
import 'package:billing_guru/features/sales/data/services/sales_local_service.dart';
import 'package:billing_guru/features/settings/presentation/widgets/receipt_logo_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('password hashes are salted and verify only the right password', () {
    final a = testHasher.hash('secret1');
    final b = testHasher.hash('secret1');
    expect(a, isNot(b));
    expect(testHasher.verify('secret1', a), isTrue);
    expect(testHasher.verify('secret2', a), isFalse);
    expect(testHasher.verify('secret1', 'garbage'), isFalse);
  });

  group('UserService', () {
    late AppDatabase database;
    late UserService users;

    setUp(() {
      database = createTestDatabase();
      users = UserService(database: database, hasher: testHasher);
    });
    tearDown(() => database.close());

    Future<AppUser> admin() => users.createUser(
      username: 'admin',
      displayName: 'Owner',
      password: 'admin123',
      role: UserRole.admin,
    );

    test('creates, authenticates and rejects bad credentials', () async {
      expect(await users.hasUsers(), isTrue, reason: 'installer is built in');
      await admin();

      final signedIn = await users.authenticate('ADMIN', 'admin123');
      expect(signedIn.displayName, 'Owner');
      expect(signedIn.isAdmin, isTrue);
      expect(
        () => users.authenticate('admin', 'wrong'),
        throwsA(isA<AuthException>()),
      );
      expect(
        () => users.authenticate('nobody', 'admin123'),
        throwsA(isA<AuthException>()),
      );
    });

    test('usernames are unique and passwords have a minimum length', () async {
      await admin();
      expect(
        () => users.createUser(
          username: 'Admin',
          displayName: '',
          password: 'whatever1',
          role: UserRole.seller,
        ),
        throwsA(isA<AuthException>()),
      );
      expect(
        () => users.createUser(
          username: 'sam',
          displayName: '',
          password: '123',
          role: UserRole.seller,
        ),
        throwsA(isA<AuthException>()),
      );
    });

    test('disabled sellers cannot sign in', () async {
      await admin();
      final seller = await users.createUser(
        username: 'sam',
        displayName: 'Sam',
        password: 'seller1',
        role: UserRole.seller,
      );
      await users.updateUser(seller.id, isActive: false);
      await expectLater(
        users.authenticate('sam', 'seller1'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            contains('disabled'),
          ),
        ),
      );
    });

    test('the last active admin cannot be demoted or disabled', () async {
      final owner = await admin();
      expect(
        () => users.updateUser(owner.id, role: UserRole.seller),
        throwsA(isA<AuthException>()),
      );
      expect(
        () => users.updateUser(owner.id, isActive: false),
        throwsA(isA<AuthException>()),
      );

      final second = await users.createUser(
        username: 'boss2',
        displayName: '',
        password: 'admin456',
        role: UserRole.admin,
      );
      await users.updateUser(owner.id, role: UserRole.seller);
      expect((await users.authenticate('admin', 'admin123')).isAdmin, isFalse);
      expect(
        () => users.updateUser(second.id, isActive: false),
        throwsA(isA<AuthException>()),
      );
    });

    test('change own password requires the current one', () async {
      final owner = await admin();
      expect(
        () => users.changeOwnPassword(owner, 'nope', 'newpass1'),
        throwsA(isA<AuthException>()),
      );
      await users.changeOwnPassword(owner, 'admin123', 'newpass1');
      expect((await users.authenticate('admin', 'newpass1')).id, owner.id);
    });

    test('sales record who made them', () async {
      final seller = await users.createUser(
        username: 'sam',
        displayName: 'Sam Seller',
        password: 'seller1',
        role: UserRole.seller,
      );
      await CheckoutRepository(database: database).saveSale(
        Sale(
          id: 's1',
          invoiceNumber: 'INV-1',
          items: const [],
          subtotalCents: 0,
          discountCents: 0,
          taxCents: 0,
          totalCents: 0,
          paymentMethod: PaymentMethod.cash,
          createdAt: DateTime(2026, 11, 15),
          syncStatus: 'pending',
          userId: seller.id,
        ),
      );
      final sale = (await SalesLocalService(database: database)
          .getSaleById('s1'))!;
      expect(sale.sellerName, 'Sam Seller');
    });
  });

  group('installer account', () {
    late AppDatabase database;
    late UserService users;

    setUp(() {
      database = createTestDatabase();
      users = UserService(database: database, hasher: testHasher);
    });
    tearDown(() => database.close());

    test('is created with the database and must change its password', () async {
      expect(await users.isFirstUse(), isTrue);
      final installer = await users.authenticate(
        installerUsername,
        installerDefaultPassword,
      );
      expect(installer.isInstaller, isTrue);
      expect(installer.mustChangePassword, isTrue);

      await users.setPassword(installer.id, 'setup-pass');
      expect(await users.isFirstUse(), isFalse);
      final again = await users.authenticate(installerUsername, 'setup-pass');
      expect(again.mustChangePassword, isFalse);
    });

    test('is hidden from admins and cannot be changed or recreated', () async {
      final installer = await users.authenticate(
        installerUsername,
        installerDefaultPassword,
      );
      expect((await users.getUsers()).where((u) => u.isInstaller), isEmpty);
      expect(
        (await users.getUsers(includeInstaller: true)).single.isInstaller,
        isTrue,
      );
      expect(
        () => users.updateUser(installer.id, isActive: false),
        throwsA(isA<AuthException>()),
      );
      expect(
        () => users.createUser(
          username: 'installer2',
          displayName: '',
          password: 'whatever1',
          role: UserRole.installer,
        ),
        throwsA(isA<AuthException>()),
      );
    });
  });

  group('permissions', () {
    const features = AppFeatures();

    test('installer: only Settings, landing there', () {
      expect(landingRoute(features, testInstaller), '/settings');
      for (final route in ['/home', '/pos', '/sales', '/expenses']) {
        expect(
          moduleRouteRedirect(route, features, testInstaller),
          '/settings',
          reason: route,
        );
      }
      expect(moduleRouteRedirect('/settings', features, testInstaller), isNull);
    });

    test('admin: everything; seller: no expenses', () {
      for (final route in ['/settings', '/expenses', '/pos']) {
        expect(moduleRouteRedirect(route, features, testAdmin), isNull);
      }
      expect(moduleRouteRedirect('/settings', features, testSeller), isNull);
      for (final route in ['/expenses']) {
        expect(
          moduleRouteRedirect(route, features, testSeller),
          '/home',
          reason: route,
        );
      }
      for (final route in ['/pos', '/sales', '/products', '/customers']) {
        expect(moduleRouteRedirect(route, features, testSeller), isNull);
      }
    });

    test('settings tabs by role', () {
      expect(testInstaller.can(Permission.configureSystem), isTrue);
      expect(testInstaller.can(Permission.manageUsers), isTrue);
      expect(testInstaller.can(Permission.manageCategories), isFalse);
      expect(testInstaller.can(Permission.backupData), isTrue);
      expect(testAdmin.can(Permission.backupData), isTrue);
      expect(testSeller.can(Permission.backupData), isFalse);
      expect(testAdmin.can(Permission.manageTax), isTrue);
      expect(testInstaller.can(Permission.manageTax), isTrue);
      expect(testAdmin.can(Permission.manageCategories), isTrue);
      expect(testSeller.can(Permission.openSettings), isTrue);
      expect(testSeller.role.permissions, [
        Permission.openSettings,
        Permission.configureReceipt,
        Permission.operate,
      ]);
      for (final user in [testInstaller, testAdmin, testSeller]) {
        expect(user.can(Permission.configureReceipt), isTrue);
      }
    });
  });

  group('admin system setup by platform', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('desktop: only the installer configures the system', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(testAdmin.can(Permission.configureSystem), isFalse);
      expect(testInstaller.can(Permission.configureSystem), isTrue);
      expect(testAdmin.can(Permission.manageUsers), isTrue);
    });

    test('Android: the admin configures the system, no user management', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(testAdmin.can(Permission.configureSystem), isTrue);
      expect(testSeller.can(Permission.configureSystem), isFalse);
      // One account per device: no Users tab for the admin.
      expect(testAdmin.can(Permission.manageUsers), isFalse);
      expect(testAdmin.can(Permission.manageProducts), isTrue);
    });
  });

  group('first-run registration', () {
    late AppDatabase database;
    late UserService users;

    setUp(() {
      database = createTestDatabase();
      users = UserService(database: database, hasher: testHasher);
    });
    tearDown(() => database.close());

    Future<AppUser> register({String username = 'owner'}) =>
        users.registerAdmin(
          firstName: ' Asha ',
          lastName: 'Rao',
          email: 'asha@example.com',
          phone: '+91 98765 43210',
          username: username,
          password: 'secret12',
        );

    test('creates an active admin with the profile details', () async {
      expect(await users.hasAdmin(), isFalse, reason: 'installer only');
      await register();
      expect(await users.hasAdmin(), isTrue);

      final signedIn = await users.authenticate('owner', 'secret12');
      expect(signedIn.isAdmin, isTrue);
      expect(signedIn.isActive, isTrue);
      expect(signedIn.displayName, 'Asha Rao');
      expect(signedIn.firstName, 'Asha');
      expect(signedIn.lastName, 'Rao');
      expect(signedIn.email, 'asha@example.com');
      expect(signedIn.phone, '+91 98765 43210');
    });

    test('runs only once', () async {
      await register();
      expect(() => register(username: 'second'), throwsA(isA<AuthException>()));
    });

    test('rejects missing or invalid details', () async {
      expect(
        () => users.registerAdmin(
          firstName: '',
          lastName: 'Rao',
          email: 'asha@example.com',
          phone: '9876543210',
          username: 'owner',
          password: 'secret12',
        ),
        throwsA(isA<AuthException>()),
      );
      expect(await users.hasAdmin(), isFalse);
    });

    test('email and phone validators', () {
      expect(UserService.validateEmail('a@b.co'), isNull);
      expect(UserService.validateEmail(''), isNotNull);
      expect(UserService.validateEmail('not-an-email'), isNotNull);
      expect(UserService.validateEmail('a@b'), isNotNull);
      expect(UserService.validatePhone('+1 (555) 123-4567'), isNull);
      expect(UserService.validatePhone('12345'), isNotNull);
      expect(UserService.validatePhone('call me'), isNotNull);
    });
  });

  testWidgets(
    'Android first run: register the admin, then sign in with it',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      tester.view.physicalSize = const Size(411 * 3, 891 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      rootBundle.clear();
      SharedPreferences.setMockInitialValues({});

      final database = createTestDatabase();
      final container = await createTestContainer(database: database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const BillingGuru(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Create your admin account'), findsOneWidget);
      expect(find.byKey(const Key('loginButton')), findsNothing);

      Future<void> fill(String key, String text) async {
        final field = find.byKey(Key(key));
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
      }

      Future<void> press(String key) async {
        // A focused field scrolls itself back into view; let go of it first.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final button = find.byKey(Key(key));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      // Step 1: account.
      await fill('regFirstName', 'Asha');
      await fill('regLastName', 'Rao');
      await fill('regEmail', 'asha@example.com');
      await fill('regPhone', '9876543210');
      await fill('regUsername', 'owner');
      await fill('regPassword', 'secret12');
      await fill('regConfirmPassword', 'secret13');
      await press('regNext');
      expect(find.text('Passwords do not match.'), findsOneWidget);
      expect(find.text('Step 1 of 5'), findsOneWidget);

      await fill('regConfirmPassword', 'secret12');
      await press('regNext');

      // Step 2: business details, without the Regional section.
      expect(find.text('Step 2 of 5'), findsOneWidget);
      expect(find.text('Your business'), findsOneWidget);
      expect(find.text('Regional'), findsNothing);
      await fill('businessNameField', '');
      await press('regNext');
      expect(find.text('Enter the business name.'), findsOneWidget);
      await fill('businessNameField', 'Asha Stores');
      await press('regNext');

      // Step 3: tax, off until switched on.
      expect(find.text('Step 3 of 5'), findsOneWidget);
      expect(find.byKey(const Key('regTaxRate')), findsNothing);
      await press('regChargeTax');
      await fill('regTaxRate', '0');
      await press('regNext');
      expect(find.textContaining('from 1 to 100'), findsOneWidget);
      await fill('regTaxRate', '5');
      await press('regNext');

      // Step 4: logo and description.
      expect(find.text('Step 4 of 5'), findsOneWidget);
      expect(find.byKey(const Key('chooseCompanyLogo')), findsOneWidget);
      await fill('businessDescriptionField', 'Fresh groceries since 1998');

      // Back keeps what was typed.
      await press('regBack');
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await press('regNext');

      // Step 5: printer, then create. Nothing is saved before this.
      await press('regNext');
      expect(find.text('Step 5 of 5'), findsOneWidget);
      expect(find.text('Bill receipt template'), findsOneWidget);
      expect(await container.read(userServiceProvider).hasAdmin(), isFalse);
      await press('regSubmit');

      final settings = container.read(appSettingsProvider);
      expect(settings.business.name, 'Asha Stores');
      expect(settings.business.description, 'Fresh groceries since 1998');
      expect(container.read(defaultTaxRateProvider), 5);

      // Login screen, with the new user ID filled in and no installer hint.
      expect(
        find.text('Admin account created. Please sign in.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('loginButton')), findsOneWidget);
      expect(find.textContaining('First time?'), findsNothing);
      final username = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('loginUsername')),
          matching: find.byType(TextField),
        ),
      );
      expect(username.controller!.text, 'owner');

      await tester.enterText(
        find.byKey(const Key('loginPassword')),
        'secret12',
      );
      await tester.tap(find.byKey(const Key('loginButton')));
      await tester.pumpAndSettle();
      final user = container.read(currentUserProvider);
      expect(user?.username, 'owner');
      expect(user?.isAdmin, isTrue);

      // Signing out returns to the login screen, not registration.
      container.read(authProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('loginButton')), findsOneWidget);
      expect(find.text('Create your admin account'), findsNothing);
    },
  );

  testWidgets(
    'desktop: installer sets up; admin and seller see their own areas',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      rootBundle.clear();

      final database = createTestDatabase();
      final container = await createTestContainer(database: database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const BillingGuru(),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> signIn(String username, String password) async {
        await tester.enterText(
          find.byKey(const Key('loginUsername')),
          username,
        );
        await tester.enterText(
          find.byKey(const Key('loginPassword')),
          password,
        );
        await tester.tap(find.byKey(const Key('loginButton')));
        await tester.pumpAndSettle();
      }

      Finder tab(String label) =>
          find.descendant(of: find.byType(TabBar), matching: find.text(label));

      // First use: hint, then the installer must replace the default password.
      expect(find.textContaining('First time?'), findsOneWidget);
      await signIn(installerUsername, installerDefaultPassword);
      expect(find.text('Set a new password'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('newPassword')),
        'setup-pass',
      );
      await tester.enterText(
        find.byKey(const Key('confirmPassword')),
        'setup-pass',
      );
      await tester.tap(find.byKey(const Key('savePasswordButton')));
      await tester.pumpAndSettle();

      // Installer lands on Settings: system tabs and Users only.
      for (final label in ['Business', 'Printer', 'Data', 'Users']) {
        expect(tab(label), findsOneWidget, reason: label);
      }
      expect(tab('Product categories'), findsNothing);
      expect(find.text('PoS'), findsNothing);
      expect(find.byKey(const Key('userMenu')), findsOneWidget);

      final service = container.read(userServiceProvider);
      await service.createUser(
        username: 'owner',
        displayName: 'Owner',
        password: 'owner123',
        role: UserRole.admin,
      );
      await service.createUser(
        username: 'sam',
        displayName: 'Sam',
        password: 'seller1',
        role: UserRole.seller,
      );

      // Admin: Users and categories in Settings, no system tabs.
      container.read(authProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(find.textContaining('First time?'), findsNothing);
      await signIn('owner', 'owner123');
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Settings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tab('Users'), findsOneWidget);
      expect(tab('Tax'), findsOneWidget);
      expect(tab('Product categories'), findsOneWidget);
      expect(tab('Business'), findsNothing);
      // Admin: Printer tab with the receipt template only, no logo.
      expect(tab('Printer'), findsOneWidget);
      await tester.tap(tab('Printer'));
      await tester.pumpAndSettle();
      expect(find.text('Bill receipt template'), findsOneWidget);
      expect(find.byType(ReceiptLogoCard), findsNothing);
      // Admin can back up, but not restore or move the backup folder.
      expect(tab('Data'), findsOneWidget);
      await tester.tap(tab('Data'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backupNow')), findsOneWidget);
      expect(find.text('Restore from backup'), findsNothing);
      expect(find.text('Choose backup folder'), findsNothing);

      // Seller: Settings with only the Printer tab's receipt template.
      container.read(authProvider.notifier).logout();
      await tester.pumpAndSettle();
      await signIn('sam', 'seller1');
      final rail = find.byType(NavigationRail);
      await tester.tap(
        find.descendant(of: rail, matching: find.text('Settings')),
      );
      await tester.pumpAndSettle();
      expect(tab('Printer'), findsOneWidget);
      for (final hiddenTab in ['Business', 'Tax', 'Data', 'Users', 'Modules']) {
        expect(tab(hiddenTab), findsNothing, reason: hiddenTab);
      }
      expect(find.text('Bill receipt template'), findsOneWidget);
      expect(find.byType(ReceiptLogoCard), findsNothing);
      for (final hidden in ['Expenses', 'Reports']) {
        expect(
          find.descendant(of: rail, matching: find.text(hidden)),
          findsNothing,
          reason: hidden,
        );
      }
      expect(
        find.descendant(of: rail, matching: find.text('Sales')),
        findsOneWidget,
      );
    },
  );
}
