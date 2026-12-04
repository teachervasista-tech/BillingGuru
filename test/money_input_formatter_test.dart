import 'package:billing_guru/core/currency/money_input.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('money fields drop letters and a second decimal mark', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: TextField(
            controller: controller,
            inputFormatters: MoneyInput.formatters,
          ),
        ),
      ),
    );

    Future<String> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      return controller.text;
    }

    expect(await type('120.50'), '120.50');
    expect(await type('2,50'), '2,50');
    expect(await type('120.5x0'), '120.5');
    expect(await type('1.2.3'), '1.2');
    expect(await type('abc'), '');
  });
}
