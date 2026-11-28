import 'dart:io';

import 'package:billing_guru/licensing/license_config.dart';
import 'package:billing_guru/licensing/license_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:license_core/license_core.dart';

void main() {
  tearDown(() => LicenseGuard.service = null);

  test('allows edits when no license service is configured', () {
    LicenseGuard.service = null;
    expect(LicenseGuard.canEdit, isTrue);
    expect(LicenseGuard.ensureCanEdit, returnsNormally);
  });

  test('blocks edits when the app is not activated', () async {
    final dir = await Directory.systemTemp.createTemp('bg_license_test');
    addTearDown(() => dir.delete(recursive: true));
    final service = LicenseService(
      config: kLicenseConfig,
      dataDir: dir,
      fingerprintReader: () async => 'test-fingerprint',
    );
    addTearDown(service.dispose);
    await service.refresh();

    LicenseGuard.service = service;
    expect(service.state?.status, LicenseStatus.notActivated);
    expect(LicenseGuard.canEdit, isFalse);
    expect(
      LicenseGuard.ensureCanEdit,
      throwsA(isA<LicenseReadOnlyException>()),
    );
  });
}
