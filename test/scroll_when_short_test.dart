import 'package:billing_guru/app/widgets/responsive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a search field keeps focus when the keyboard makes the screen '
      'short', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScrollWhenShort(
            child: Column(
              children: [
                const TextField(key: Key('search')),
                Expanded(child: ListView(children: const [Text('row')])),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('search')));
    await tester.pump();
    final editable = find.descendant(
      of: find.byKey(const Key('search')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);

    // The keyboard opens: 400 px left, below the 480 px minimum.
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });
}
