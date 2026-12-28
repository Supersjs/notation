import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/review/quotes.dart';
import 'package:notes/screens/quotes_panel.dart';

const _used = Quote(noteId: 'r', noteTitle: 'Reading', marks: [QuoteMark(page: 30, rect: Rect.zero, color: 0x66FFFF00)], text: 'not everyone could follow', pageLabel: '31', anchor: 'a', fileKey: 'k', fileName: 'Kant.pdf');
const _fresh = Quote(noteId: 'r', marks: [QuoteMark(page: 2, rect: Rect.zero, color: 0x6669F0AE)], text: 'most people would lie to save a friend', pageLabel: '3', anchor: 'b', fileKey: 'm', fileName: 'Mill.pdf');
const _scan = Quote(noteId: 'r', marks: [QuoteMark(page: 4, rect: Rect.zero, color: 0x66FFFF00)], text: '', pageLabel: '5', anchor: 'c', fileKey: 'm', fileName: 'Mill.pdf');

const _document = '# Is lying ever permitted?\n\n> “not everyone could follow” (Kant, p. 31)\n';

void main() {
  Future<void> show(WidgetTester tester, {double width = 520, double scale = 1, List<String>? inserted, List<Quote>? went}) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: QuotesPanel(
            load: (_) async => const QuotesData(quotes: [_used, _fresh, _scan], names: {0x69F0AE: 'Evidence'}),
            document: () => _document,
            courseName: 'Reading',
            onGo: (q) => went?.add(q),
            onInsert: (q, heading) async => inserted?.add(q.anchor),
            onType: (q, text) async {},
            onPutUnder: (q, heading) async {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> reach(WidgetTester tester, Finder finder) =>
      tester.scrollUntilVisible(finder, 120, scrollable: find.descendant(of: find.byKey(const ValueKey('quotes-list')), matching: find.byType(Scrollable)).first);

  testWidgets('the quote in the document is used; another can be put in and gone to', (tester) async {
    final inserted = <String>[];
    final went = <Quote>[];
    await show(tester, inserted: inserted, went: went);
    expect(find.text('3 highlights from 2 PDFs'), findsOneWidget);
    await reach(tester, find.byKey(const ValueKey('quote-insert-b')));
    expect(find.byKey(const ValueKey('quote-insert-a')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('quote-insert-b')));
    await tester.pumpAndSettle();
    expect(inserted, ['b']);
    await reach(tester, find.byKey(const ValueKey('quote-go-b')));
    await tester.tap(find.byKey(const ValueKey('quote-go-b')));
    expect(went.single.anchor, 'b');
  });

  testWidgets('only what is not used, and a search', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('quotes-unused')));
    await tester.pumpAndSettle();
    expect(find.text('“not everyone could follow”'), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('quotes-search')), 'friend');
    await tester.pumpAndSettle();
    await reach(tester, find.text('“most people would lie to save a friend”'));
    expect(find.text('The text here could not be read.'), findsNothing);
  });

  for (final width in [400.0, 320.0]) {
    testWidgets('fits a narrow screen with large text ($width)', (tester) async {
      await show(tester, width: width, scale: 1.6);
      await reach(tester, find.byKey(const ValueKey('quote-type-c')));
      expect(tester.takeException(), isNull);
    });
  }
}
