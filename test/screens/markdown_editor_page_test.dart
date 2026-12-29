import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/screens/markdown_editor_page.dart';

void main() {
  test('pointsOf strips list prefixes and skips blank lines', () {
    expect(
      pointsOf('- First\n* Second\n• Third\n1. Fourth\n2) Fifth\n\nPlain'),
      ['First', 'Second', 'Third', 'Fourth', 'Fifth', 'Plain'],
    );
  });

  testWidgets('narrow viewport switches between Write and Preview', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => editMarkdown(context, title: 'Summary', initial: ''),
          child: const Text('Open'),
        ),
      ),
    ));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('markdown-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown-preview')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('markdown-field')), 'Hello world');
    await tester.pump();
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('markdown-field')), findsNothing);
    expect(
      find.descendant(of: find.byKey(const ValueKey('markdown-preview')), matching: find.text('Hello world')),
      findsOneWidget,
    );
  });

  testWidgets('wide viewport debounces preview and saves on Ctrl+S', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            saved = await editMarkdown(context, title: 'Notes', initial: 'Start');
          },
          child: const Text('Open'),
        ),
      ),
    ));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('markdown-mode')), findsNothing);
    expect(find.byKey(const ValueKey('markdown-preview')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('markdown-field')), 'Updated');
    await tester.pump();
    // Debounce has not fired yet, so preview still shows the previous text.
    expect(
      find.descendant(of: find.byKey(const ValueKey('markdown-preview')), matching: find.text('Start')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: find.byKey(const ValueKey('markdown-preview')), matching: find.text('Updated')),
      findsOneWidget,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(saved, 'Updated');
  });
}
