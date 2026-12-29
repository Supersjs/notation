import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/shortcuts/key_combo.dart';
import 'package:notes/shortcuts/shortcut_service.dart';

void main() {
  test('bare Alt combinations do not count as worksInText', () {
    expect(KeyCombo(LogicalKeyboardKey.digit1, alt: true).worksInText, isFalse);
    expect(KeyCombo(LogicalKeyboardKey.digit2, alt: true).worksInText, isFalse);
    expect(KeyCombo(LogicalKeyboardKey.keyE, alt: true).worksInText, isFalse);
    expect(KeyCombo(LogicalKeyboardKey.digit2, ctrl: true, alt: true).worksInText, isTrue);
    expect(KeyCombo(LogicalKeyboardKey.digit2, meta: true, alt: true).worksInText, isTrue);
  });

  testWidgets('ShortcutService ignores keys while focused EditableText has an active IME composing range', (tester) async {
    final service = ShortcutService.inMemory(mac: false);
    final called = <String>[];
    bool handler(String id) {
      called.add(id);
      return true;
    }

    service.addHandler(handler);
    addTearDown(() => service.removeHandler(handler));

    final focus = FocusNode();
    final controller = TextEditingController();
    addTearDown(() {
      focus.dispose();
      controller.dispose();
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TextField(controller: controller, focusNode: focus))));
    focus.requestFocus();
    await tester.pump();

    // Active non-collapsed composing range: shortcut must be ignored.
    controller.value = const TextEditingValue(
      text: 'ni',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(called, isEmpty);

    // Once composing finishes, Ctrl+K dispatches again.
    controller.value = const TextEditingValue(
      text: '你',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange.empty,
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(called, ['app.palette']);
  });
}
