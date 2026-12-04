import 'package:flutter/material.dart';

/// Selects all of [controller]'s text when the field inside [child] gains
/// focus, so typing into a pre-filled number (tax 18, stock 0, a price
/// being edited) replaces it instead of adding digits after it.
class SelectAllOnFocus extends StatelessWidget {
  const SelectAllOnFocus({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        if (!hasFocus) return;
        // After the field has placed its own cursor.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: controller.text.length,
          );
        });
      },
      child: child,
    );
  }
}
