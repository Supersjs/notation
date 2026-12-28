import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/models/pdf_models.dart';
import 'package:notes/review/ai_role.dart';
import 'package:notes/review/essay_look.dart';
import 'package:notes/review/quote_reader.dart';
import 'package:notes/review/quotes.dart';
import 'package:notes/screens/quotes_panel.dart';

import '../support/temp_dir.dart';
import 'study_day.dart';

/// Day 8, from the reading to a cited essay: what was highlighted is a list of quotes, one is put into the essay with its source and
/// page, the list knows it is used, the look over the argument takes no quote that is not in the sources, and the exported text keeps the
/// citation without the link into the app.
void main() {
  setUpAll(AppDatabase.initFfi);

  testWidgets('Day 8: highlight, quote, check', (tester) async {
    screen(tester, const Size(600, 900));
    late List<Quote> quotes;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('day8');
      addTearDown(() => deleteTree(dir));
      final db = await AppDatabase.open(path: '${dir.path}/notes.db');
      final repository = NoteRepository(db);
      final id = await repository.createNote(title: 'Reading');
      final note = (await repository.loadNote(id))!
        ..pdfPath = 'kant.pdf'
        ..pdfName = 'Kant.pdf'
        ..pdfSha256 = 'abc'
        ..pdfPageCount = 1
        ..highlights = {
          0: [PdfHighlight(rect: const Rect.fromLTRB(90, 100, 260, 120), color: const Color(0x66FFFF00))],
        };
      await repository.saveNote(note);
      final reader = QuoteReader(repository,
          labels: (_) async => ['31'],
          pages: (path, pages) async => {
                0: PdfPageWords(pageWidth: 400, pageHeight: 500, lines: [
                  PdfTextLine(xMin: 45, yMin: 50, xMax: 130, yMax: 60, text: 'rule holds', words: [
                    PdfTextWord(xMin: 45, yMin: 50, xMax: 80, yMax: 60, text: 'rule', startIndex: 0, endIndex: 4),
                    PdfTextWord(xMin: 85, yMin: 50, xMax: 130, yMax: 60, text: 'holds', startIndex: 5, endIndex: 10),
                  ]),
                ]),
              });
      quotes = await reader.of([id]);
    });
    expect(quotes.single.text, 'rule holds', reason: 'step 1: the highlight is a quote');
    expect(quotes.single.pageLabel, '31');

    // 2. Put it into the essay; the list knows that it is used
    var essay = '# Is the rule general?\n\nIt is often said so.\n';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: QuotesPanel(
          load: (_) async => QuotesData(quotes: quotes, names: const {}),
          document: () => essay,
          courseName: 'Reading',
          onGo: (_) {},
          onInsert: (q, heading) async => essay = '$essay\n${quoteBlock(q)}\n',
          onType: (q, text) async {},
          onPutUnder: (q, heading) async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tapWhenThere(tester, find.byKey(ValueKey('quote-insert-${quotes.single.anchor}')), 'step 2: the quote can be put in');
    await tester.pumpAndSettle();
    expect(essay, contains('rule holds'));
    expect(essay, contains('31'));
    expect(isUsed(quotes.single, plainQuote(essay)), isTrue, reason: 'step 2: and counts as used');

    // 3. The look over the argument takes no quote that the sources do not have
    final look = essayLookAnswer('The source says “the rule never holds anywhere”. You quote “rule holds”.', [essay, quotes.single.text],
        role: AiRole.youFirst, leftOut: '[left out]');
    expect(look.look, contains('[left out]'));
    expect(look.proposal, isNull, reason: 'step 3: you write first, so no outline is offered');

    // 4. What is exported keeps the quote and its page, not the link into the app
    final out = withoutQuoteLinks(essay);
    expect(out, contains('rule holds'));
    expect(out, contains('31'));
    expect(out, isNot(contains('notation:')));
  });
}
