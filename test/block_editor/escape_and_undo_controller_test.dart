import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/block_editor/block_editor.dart';
import 'package:notes/markdown/live_markdown.dart';
import 'package:notes/markdown/writing_shortcuts.dart';
import 'package:notes/widgets/document_sheet.dart';

void main() {
  testWidgets('Escape inside DocumentSheet unfocuses BlockEditor', (tester) async {
    final controller = LiveMarkdownController()..setDirectly(const TextEditingValue(text: 'Hello', selection: TextSelection.collapsed(offset: 5)));
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DocumentSheet(
              controller: controller,
              width: 600,
              minHeight: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final blockFocus = tester.widget<BlockEditor>(find.byType(BlockEditor)).focusNode;
    expect(blockFocus.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(blockFocus.hasFocus, isFalse);
  });

  testWidgets('Shift+Tab dedents inside a list and traverses focus outside a list', (tester) async {
    final controller = LiveMarkdownController()
      ..setDirectly(const TextEditingValue(text: '  - item', selection: TextSelection.collapsed(offset: 8)));
    final beforeFocus = FocusNode(debugLabel: 'before');
    addTearDown(() {
      controller.dispose();
      beforeFocus.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ElevatedButton(focusNode: beforeFocus, onPressed: () {}, child: const Text('Before')),
              Expanded(
                child: SingleChildScrollView(
                  child: DocumentSheet(
                    controller: controller,
                    width: 600,
                    minHeight: 300,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final blockFocus = tester.widget<BlockEditor>(find.byType(BlockEditor)).focusNode;
    expect(blockFocus.hasFocus, isTrue);

    // Inside a list: Shift+Tab dedents and stays focused.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.text, '- item');
    expect(blockFocus.hasFocus, isTrue);

    // Outside a list: Shift+Tab lets focus traversal move to the previous focusable control.
    controller.setDirectly(const TextEditingValue(text: 'plain line', selection: TextSelection.collapsed(offset: 10)));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.text, 'plain line');
    expect(beforeFocus.hasFocus, isTrue);
  });

  test('tabIn returns true when handled and false for Shift+Tab outside a list', () {
    final c = LiveMarkdownController()..setDirectly(const TextEditingValue(text: 'plain', selection: TextSelection.collapsed(offset: 5)));
    addTearDown(c.dispose);
    expect(tabIn(c, back: true), isFalse);
    expect(tabIn(c, back: false), isTrue);
    expect(c.text, 'plain\t');
  });

  testWidgets('BlockEditor wires external undoController and onUndoTriggered', (tester) async {
    final controller = LiveMarkdownController()..setDirectly(const TextEditingValue(text: 'one', selection: TextSelection.collapsed(offset: 3)));
    final focus = FocusNode();
    final undo = UndoHistoryController();
    var triggered = 0;
    addTearDown(() {
      controller.dispose();
      focus.dispose();
      undo.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlockEditor(
            controller: controller,
            focusNode: focus,
            style: const TextStyle(fontSize: 16),
            width: 400,
            autofocus: true,
            undoController: undo,
            onUndoTriggered: () => triggered++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));

    controller.setDirectly(const TextEditingValue(text: 'one two', selection: TextSelection.collapsed(offset: 7)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(undo.value.canUndo, isTrue);

    undo.undo();
    await tester.pump();
    expect(controller.text, 'one');
    expect(triggered, 1);

    undo.redo();
    await tester.pump();
    expect(controller.text, 'one two');
    expect(triggered, 2);
  });
}
