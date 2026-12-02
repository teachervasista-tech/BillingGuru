import 'package:billing_guru/features/settings/presentation/widgets/phone_sync_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_container.dart';

void main() {
  testWidgets('phone tab offers pairing when not paired', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = await createTestContainer(database: createTestDatabase());
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: PhoneSyncTab())),
      ),
    );
    await tester.pump();
    expect(find.text('Pair with your PC'), findsWidgets);
  });
}
