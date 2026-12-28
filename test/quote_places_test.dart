import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notation_content/data/note_data.dart';
import 'package:notation_content/data/note_pdfs.dart';
import 'package:notes/core/page_moves.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/data/page_move_repository.dart';
import 'package:notes/models/pdf_models.dart';
import 'package:notes/review/quote_reader.dart';
import 'package:notes/review/quotes.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A quote's link, source, typed words and heading stay right when its file is written anew: pages put in front, slides replaced.

/// One line "the rule holds" on every page asked for, but none of page [scanned].
QuotePages _words({int? scanned}) => (path, pages) async => {
      for (final p in pages)
        if (p != scanned)
          p: PdfPageWords(pageWidth: 800, pageHeight: 1000, lines: [
            PdfTextLine(xMin: 20, yMin: 50, xMax: 200, yMax: 60, text: 'the rule holds', words: [
              PdfTextWord(xMin: 20, yMin: 50, xMax: 60, yMax: 60, text: 'the', startIndex: 0, endIndex: 3),
              PdfTextWord(xMin: 70, yMin: 50, xMax: 120, yMax: 60, text: 'rule', startIndex: 4, endIndex: 8),
              PdfTextWord(xMin: 130, yMin: 50, xMax: 200, yMax: 60, text: 'holds', startIndex: 9, endIndex: 14),
            ]),
          ]),
    };

PdfHighlight _mark(String id, Rect rect) => PdfHighlight(id: id, rect: rect, color: const Color(0x66FFFF00));

const _onWords = Rect.fromLTRB(70, 50, 120, 60), _onScan = Rect.fromLTRB(20, 400, 300, 420);

void main() {
  setUpAll(AppDatabase.initFfi);

  for (final several in [false, true]) {
    test('pages put in front and slides replaced (${several ? 'several PDFs' : 'one PDF'})', () async {
      final db = await AppDatabase.open(path: inMemoryDatabasePath);
      addTearDown(db.close);
      final repository = NoteRepository(db);
      final id = await repository.createNote(title: 'Reading');

      NotePdfs? table(String sha, {bool front = false}) => !several
          ? null
          : NotePdfs([NotePdf(name: 'a.pdf', path: 'a', sha256: sha, pages: 2), const NotePdf(name: 'b.pdf', path: 'b', sha256: 'b', pages: 1)],
              [if (front) const PdfPageRef.blank(), const PdfPageRef(0, 0), const PdfPageRef(0, 1), const PdfPageRef(1, 0)]);
      NoteData note(String sha, {int at = 0, Rect words = _onWords, bool front = false}) => NoteData(
            id: id,
            pdfPath: 'a',
            pdfName: 'a.pdf',
            pdfSha256: sha,
            pdfs: table(sha, front: front),
            nativePages: {if (front) 0},
            highlights: {
              at: [_mark('words', words)],
              at + 1: [_mark('scan', _onScan)],
            },
          );

      var reader = QuoteReader(repository, pages: _words(scanned: 1), labels: (_) async => null);
      final before = await reader.of([id], open: note('v1'));
      expect([for (final q in before) q.text], ['rule', '']);
      final quote = before.first;
      final link = quoteBlock(quote, key: 'kant').split('#$quoteFragment').last.replaceAll(')', '');
      await reader.store.saveSource(id, quote.fileKey, 'kant', marks: {for (final q in before) ...q.markIds});
      await reader.store.saveTypedText(id, before[1].anchor, 'typed from the scan');
      await reader.store.putUnder('essay', quote.markIds, 'Claims');

      Future<void> check(NoteData now, int page) async {
        reader = QuoteReader(repository, pages: _words(scanned: page + 1), labels: (_) async => null);
        final found = await reader.of([id], open: now);
        expect([for (final q in found) q.anchor], ['words', 'scan']);
        expect(found[1].text, 'typed from the scan');
        expect(await reader.store.sourceFor(id, found.first.fileKey, marks: {for (final q in found) ...q.markIds}, onlyFile: found.first.onlyFile), 'kant');
        expect((await reader.store.headingsOfNote('essay'))[found.first.anchor], 'Claims');
        expect(pageOfAnchor(link, now, await PageMoveStore(db).of(id)), page);
      }

      // a page is put in front: the file is written anew
      await PageMoveStore(db).record(id, 3, (i) => i + 1);
      await check(note('v2', at: 1, front: several), 1);
      // the slides are replaced by a corrected file: the marks move with their words
      await check(note('v3', at: 1, words: const Rect.fromLTRB(70, 49, 121, 61), front: several), 1);
      // the mark is taken away: the link still goes where its page went
      final bare = note('v3', at: 1, front: several)..highlights.clear();
      expect(pageOfAnchor(link, bare, await PageMoveStore(db).of(id)), 1);
      expect(pageOfAnchor('nonsense', bare, PageMoves.empty), isNull);
    });
  }
}
