import 'package:license_core/license_core.dart';

// Fill these in ONCE before your first release. Keep them in code: never
// read them from a file the client could replace.

/// Keygen dashboard -> Settings -> "Ed25519 public key" (64 hex characters).
const kKeygenPublicKey =
    'c05dc11d0d730dafe0cc955eb7c820dc7a03612f0a158e45deac8ba0036e6796';

/// Random text. NEVER change after release, or every client's Machine ID
/// changes and they all need new license files.
const kFingerprintSalt = 'GabbarSing@1975';

/// Random text used to sign the saved "last seen" date.
const kClockSecret = 'Basanthi@1975';

/// Shown on the license screen.
const kSupportContact =
    'Call/WhatsApp +91-9000785677  ·  admin@vasista-tech.com';

const kLicenseConfig = LicenseConfig(
  keygenPublicKey: kKeygenPublicKey,
  fingerprintSalt: kFingerprintSalt,
  clockSecret: kClockSecret,
  // Must match KEYGEN_GRACE_DAYS in the admin tool.
  rules: LicenseRules(warnDays: 30, graceDays: 15),
  appVersion: '2.3.0',
);
