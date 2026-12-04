import 'package:billing_guru/app/widgets/select_all_on_focus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('moving to a pre-filled field with Next selects its value', (
    tester,
  ) async {
    final first = TextEditingController();
    final tax = TextEditingController(text: '18');
    addTearDown(first.dispose);
    addTearDown(tax.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Column(
            children: [
              TextField(
                controller: first,
                textInputAction: TextInputAction.next,
              ),
              SelectAllOnFocus(
                controller: tax,
                child: TextField(controller: tax),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();

    expect(tax.selection, const TextSelection(baseOffset: 0, extentOffset: 2));
  });
}
