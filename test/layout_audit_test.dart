// Layout and accessibility audit of every module on Android phone and tablet
// sizes, at normal and large text (Android "Font size: largest" ≈ 200%).
//
// Fails on any RenderFlex overflow or any failed Flutter accessibility
// guideline (48 dp tap targets, labelled tap targets, text contrast).
import 'package:billing_guru/app/router/app_router.dart';
import 'package:billing_guru/core/config/app_features.dart';
import 'package:billing_guru/core/settings/app_settings_provider.dart';
import 'package:billing_guru/core/tax/tax_rate_provider.dart';
import 'package:billing_guru/core/printing/receipt_template_provider.dart';
import 'package:billing_guru/features/auth/presentation/screens/login_screen.dart';
import 'package:billing_guru/features/auth/presentation/screens/registration_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

class _Device {
  const _Device(this.name, this.logicalSize, this.dpr);
  final String name;
  final Size logicalSize;
  final double dpr;
}

const _devices = [
  _Device('phone', Size(411, 891), 2.625), // Pixel-class phone
  _Device('small phone', Size(360, 740), 3), // narrow Android phone
  _Device('tablet', Size(800, 1280), 2), // 10" tablet portrait
];

const _textScales = [1.0, 2.0];

const _routes = [
  '/home',
  '/dashboard',
  '/pos',
  '/products',
  '/customers',
  '/sales',
  '/expenses',
  '/reports',
  '/inventory',
  '/settings',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(rootBundle.clear);

  for (final device in _devices) {
    for (final scale in _textScales) {
      for (final route in _routes) {
        testWidgets(
          '${device.name} @${scale}x $route',
          variant: TargetPlatformVariant.only(TargetPlatform.android),
          (tester) async {
            SharedPreferences.setMockInitialValues({});
            tester.view.devicePixelRatio = device.dpr;
            tester.view.physicalSize = device.logicalSize * device.dpr;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );

            final db = createTestDatabase();
            final container = await createTestContainer(
              user: testAdmin,
              database: db,
            );
            addTearDown(container.dispose);
            final settings = container.read(appSettingsProvider.notifier);
            for (final key in AppFeatures.allKeys) {
              await settings.setFeature(key, true);
            }
            await container
                .read(defaultTaxRateProvider.notifier)
                .loadSavedTaxRate();
            await container
                .read(receiptTemplateProvider.notifier)
                .loadSavedTemplate();

            final problems = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (details) {
              final text = details.exceptionAsString();
              if (text.contains('overflowed')) {
                final where = RegExp(r'lib/[\w/]+\.dart:\d+')
                    .firstMatch(details.toString())
                    ?.group(0);
                problems.add('OVERFLOW $where: ${text.split('\n').first}');
              } else if (!text.contains('MissingPluginException') &&
                  !text.contains('No implementation found')) {
                problems.add('ERROR: ${text.split('\n').first}');
              }
            };

            final router = container.read(appRouterProvider);
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: container,
                child: MaterialApp.router(routerConfig: router),
              ),
            );
            // Bounded pumping: some screens show endless progress indicators.
            Future<void> settle() async {
              for (var i = 0; i < 20; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 20)),
                );
                await tester.pump(const Duration(milliseconds: 100));
              }
            }

            try {
              router.go(route);
              await settle();

              Future<void> audit(String where) async {
                for (final guideline in [
                  androidTapTargetGuideline,
                  labeledTapTargetGuideline,
                  textContrastGuideline,
                ]) {
                  final result = await guideline.evaluate(tester);
                  if (!result.passed) {
                    problems.add(
                      'A11Y $where: ${result.reason?.trim().split('\n').take(6).join(' | ')}',
                    );
                  }
                }
              }

              await audit(route);

              // Settings and other tabbed screens: audit every tab.
              final tabs = find.byType(Tab);
              final tabCount = tabs.evaluate().length;
              for (var i = 1; i < tabCount; i++) {
                await tester.tap(tabs.at(i), warnIfMissed: false);
                await settle();
                await audit('$route tab $i');
              }
            } catch (e) {
              problems.add('EXCEPTION: $e');
            } finally {
              FlutterError.onError = previous;
            }
            if (problems.isNotEmpty) {
              fail(problems.toSet().join('\n'));
            }
          },
        );
      }

      // Signed-out screens: first-run registration and sign-in.
      for (final (name, screen) in const [
        ('registration', RegistrationScreen()),
        ('login', LoginScreen()),
      ]) {
        testWidgets(
          '${device.name} @${scale}x $name',
          variant: TargetPlatformVariant.only(TargetPlatform.android),
          (tester) async {
            tester.view.devicePixelRatio = device.dpr;
            tester.view.physicalSize = device.logicalSize * device.dpr;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final db = createTestDatabase();
            final container = await createTestContainer(database: db);
            addTearDown(() async {
              container.dispose();
              await db.close();
            });

            final problems = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (details) =>
                problems.add(details.exceptionAsString().split('\n').first);
            try {
              await tester.pumpWidget(
                UncontrolledProviderScope(
                  container: container,
                  child: MaterialApp(home: screen),
                ),
              );
              await tester.pumpAndSettle();
              for (final guideline in [
                androidTapTargetGuideline,
                labeledTapTargetGuideline,
                textContrastGuideline,
              ]) {
                final result = await guideline.evaluate(tester);
                if (!result.passed) {
                  problems.add('A11Y: ${result.reason?.trim()}');
                }
              }
            } finally {
              FlutterError.onError = previous;
            }
            if (problems.isNotEmpty) fail(problems.toSet().join('\n'));
          },
        );
      }
    }
  }
}
