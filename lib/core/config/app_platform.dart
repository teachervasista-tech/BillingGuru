import 'package:flutter/foundation.dart';

/// Where the app is running. One code base serves the Windows/macOS/Linux
/// desktop builds and the Google Play (Android) build; the differences are
/// decided here so the rest of the app asks one question.
abstract final class AppPlatform {
  /// Test runs only: `flutter test --dart-define=BG_TEST_PLATFORM=desktop`
  /// runs the suite as the desktop build. (`flutter test` otherwise always
  /// reports Android.) Tests that pick a platform themselves, with
  /// `TargetPlatformVariant`, keep it. Always empty in app builds.
  static const _testPlatform = String.fromEnvironment('BG_TEST_PLATFORM');

  /// Android or iOS: no free-form file system, no window to close.
  static bool get isMobile {
    if (kIsWeb) return false;
    if (_testPlatform == 'desktop' &&
        debugDefaultTargetPlatformOverride == null) {
      return false;
    }
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Windows, macOS or Linux.
  static bool get isDesktop => !kIsWeb && !isMobile;

  /// The desktop builds are unlocked with a Keygen license key. Store builds
  /// (Google Play) are paid up front, so the store handles the purchase and
  /// Keygen is not used: Play policy forbids unlocking with outside keys.
  static bool get usesKeygenLicense => isDesktop;

  /// Word used in user-facing text: "this computer" / "this device".
  static String get deviceNoun => isMobile ? 'device' : 'computer';
}
