import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/models/pdf_models.dart';
import 'package:notes/review/quote_reader.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A page 400 points wide (half the page units of a note) with one line of words.
Future<Map<int, PdfPageWords>> _words(String path, Set<int> pages) async => {
      for (final p in pages)
        if (p == 0)
          p: PdfPageWords(pageWidth: 400, pageHeight: 500, lines: [
            PdfTextLine(xMin: 20, yMin: 50, xMax: 150, yMax: 60, text: 'the rule holds', words: [
              PdfTextWord(xMin: 20, yMin: 50, xMax: 40, yMax: 60, text: 'the', startIndex: 0, endIndex: 3),
              PdfTextWord(xMin: 45, yMin: 50, xMax: 80, yMax: 60, text: 'rule', startIndex: 4, endIndex: 8),
              PdfTextWord(xMin: 85, yMin: 50, xMax: 130, yMax: 60, text: 'holds', startIndex: 9, endIndex: 14),
            ]),
          ]),
    };

void main() {
  setUpAll(AppDatabase.initFfi);

  test('a highlight is read with its words and printed page; a locked note is not read while it is closed', () async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final repository = NoteRepository(db);
    final id = await repository.createNote(title: 'Reading');
    final note = (await repository.loadNote(id))!
      ..pdfPath = 'kant.pdf'
      ..pdfName = 'Kant.pdf'
      ..pdfSha256 = 'abc'
      ..pdfPageCount = 1
      ..highlights = {
        // (the words "rule" and "holds", in the page units of a note)
        0: [
          PdfHighlight(rect: const Rect.fromLTRB(90, 100, 160, 120), color: const Color(0x66FFFF00)),
          PdfHighlight(rect: const Rect.fromLTRB(170, 100, 260, 120), color: const Color(0x66FFFF00)),
        ],
      };
    await repository.saveNote(note);
    final reader = QuoteReader(repository, pages: _words, labels: (_) async => ['31']);
    final quote = (await reader.of([id])).single;
    expect(quote.text, 'rule holds');
    expect(quote.pageLabel, '31');

    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [id]);
    expect(await reader.of([id]), isEmpty);
    // (open in the editor it is read from what the editor holds)
    expect(await reader.of([id], open: note), hasLength(1));
  });
}
