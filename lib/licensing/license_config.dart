// Keygen.sh licensing settings for Katha Pustakam.
//
// These are compiled into the app on purpose. Never read them from a file
// or environment variable the client could replace. See
// docs/licensing-keygen.md for where each value comes from.

/// Keygen dashboard -> Settings -> Account ID (a UUID).
/// Needed for online activation and renewal checks.
const kKeygenAccountId = '7074c29e-d1dc-4a2b-bb86-e96fe761303a';

/// Keygen dashboard -> Settings -> Public keys -> "Ed25519 public key"
/// (64 hex characters). Keygen keeps the matching private key and signs
/// every machine file with it; the app only needs this public half.
const kKeygenPublicKey =
    'c05dc11d0d730dafe0cc955eb7c820dc7a03612f0a158e45deac8ba0036e6796';

/// Optional: Keygen product ID for Katha Pustakam. When set, licenses of other
/// products in the same Keygen account are refused.
const kKeygenProductId = '';

/// Keygen API root.
const kKeygenApiBase = 'https://api.keygen.sh/v1';

/// Random text. NEVER change after release, or every client's Machine ID
/// changes and each machine has to be activated again.
const kFingerprintSalt = 'GabbarSing@1975';

/// Random text used to sign the saved "last seen" date.
const kClockSecret = 'Basanthi@1975';

/// Shown on the license screen.
const kSupportContact =
    'Call/WhatsApp +91-9000785677  ·  admin@vasista-tech.com';

/// Days before the end date when the yellow renewal banner appears.
const kWarnDays = 30;

/// Days after the end date during which the app still works fully
/// (red banner). After that it is read-only.
const kGraceDays = 15;

/// Lifetime of machine files the app checks out online. The app renews the
/// file automatically while it can reach Keygen, so this only matters for
/// a machine that stays offline.
const kMachineFileTtl = Duration(days: 30);

/// How often the app contacts Keygen (when online) to pick up renewals,
/// suspensions and deactivations made in the dashboard.
const kOnlineCheckEvery = Duration(hours: 6);
