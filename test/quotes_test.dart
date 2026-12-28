import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notation_content/data/note_pdfs.dart';
import 'package:notes/models/pdf_models.dart';
import 'package:notes/review/quote_reader.dart';
import 'package:notes/review/quotes.dart';

/// Passages from marks and the words under them, on invented pages.

/// A page whose lines are [lines], each word 10 units a letter, lines 20 apart.
PdfPageWords page(List<String> lines) => PdfPageWords(pageWidth: 800, pageHeight: 1100, lines: [
      for (final (row, text) in lines.indexed)
        () {
          var x = 50.0;
          final words = <PdfTextWord>[];
          for (final w in text.split(' ')) {
            words.add(PdfTextWord(xMin: x, yMin: 100.0 + row * 20, xMax: x + w.length * 10, yMax: 112.0 + row * 20, text: w, startIndex: 0, endIndex: 0));
            x += w.length * 10 + 8;
          }
          return PdfTextLine(xMin: 50, yMin: 100.0 + row * 20, xMax: x - 8, yMax: 112.0 + row * 20, text: text, words: words);
        }(),
    ]);

/// A mark over each of the words [from]..[to] (counted through the page).
List<QuoteMark> marks(PdfPageWords words, int from, int to, {int at = 0, int color = 0x66FFFF00}) {
  final all = [for (final l in words.lines) ...l.words];
  return [for (final w in all.sublist(from, to + 1)) QuoteMark(page: at, rect: Rect.fromLTRB(w.xMin, w.yMin, w.xMax, w.yMax), color: color)];
}

void main() {
  test('words over several lines are one passage, and a word cut at a line end is whole again', () {
    final p = page(['A rule that not every-', 'one could follow fails', 'the test entirely.']);
    expect([for (final q in passagesOf(marks(p, 1, 9), {0: p})) q.text], ['rule that not everyone could follow fails the']);
  });

  test('a hyphen before a capital stays', () {
    expect(joinLines(['the Anglo-', 'Saxon law']), 'the Anglo-Saxon law');
    expect(joinLines(['the rea-', 'son']), 'the reason');
  });

  test('a passage goes on over a page break, past a page number', () {
    final first = page(['Kant gives a test for', 'any rule we act', '31']);
    final second = page(['on. A rule that', 'fails it is out.']);
    final found = passagesOf([...marks(first, 5, 8), ...marks(second, 0, 0, at: 1)], {0: first, 1: second});
    expect(found, hasLength(1));
    expect(found.single.text, 'any rule we act on.');
    expect(found.single.marks, hasLength(5));
  });

  test('two colours, or words apart, are two passages', () {
    final p = page(['one two three four five six']);
    final found = passagesOf([...marks(p, 0, 1), ...marks(p, 2, 2, color: 0x6669F0AE), ...marks(p, 4, 5)], {0: p});
    expect([for (final q in found) q.text], ['one two', 'three', 'five six']);
  });

  test('marks over no words are a passage with no text, line under line', () {
    const a = QuoteMark(page: 0, rect: Rect.fromLTRB(50, 100, 300, 112), color: 1);
    const b = QuoteMark(page: 0, rect: Rect.fromLTRB(50, 118, 200, 130), color: 1);
    const c = QuoteMark(page: 0, rect: Rect.fromLTRB(50, 400, 200, 412), color: 1);
    final found = passagesOf(const [a, b, c], const {});
    expect([for (final q in found) (q.marks.length, q.text)], [(2, ''), (1, '')]);
  });

  test('the printed page number is the label of the PDF, else its page', () {
    expect(printedPage(['i', 'ii', '31'], 2), '31');
    expect(printedPage(['', ''], 1), '2');
    expect(printedPage(null, 4), '5');
  });

  group('a passage something else claims to quote', () {
    const source = 'A rule that not every-\none could follow fails it.';
    String check(String answer) => withoutInventedQuotes(answer, const [source], leftOut: '[left out]');

    test('stays when it is there apart from spaces and hyphenation', () {
      expect(check('Kant says “not everyone could follow” here.'), 'Kant says “not everyone could follow” here.');
      expect(check('"A rule ... could follow fails it."'), '"A rule ... could follow fails it."');
      expect(check('> “A rule that not everyone could follow” [@kant, p. 31]'), '> “A rule that not everyone could follow” [@kant, p. 31]');
    });

    test('is left out when a word is another, or it is made up', () {
      expect(check('Kant says “not anyone could follow” here.'), 'Kant says [left out] here.');
      expect(check('Before.\n> Lying is always wrong and never to be done.\nAfter.'), 'Before.\n[left out]\nAfter.');
    });

    test('one or two words are a term', () {
      expect(check('the “categorical imperative” of Kant'), 'the “categorical imperative” of Kant');
    });
  });

  group('in the document', () {
    const quote = Quote(noteId: 'n', marks: [QuoteMark(page: 4, rect: Rect.zero, color: 1)], text: 'not everyone could follow', pageLabel: '31', anchor: 'a', fileName: 'Kant.pdf');
    const document = '# Is lying permitted?\n\nText.\n\n## An objection\n\n> “not everyone could follow” [@kant, p. 31]\n';

    test('the block cites the source and the printed page, and exports leave the link out', () {
      final block = quoteBlock(quote, key: 'kant');
      expect(block, '> “not everyone could follow” [@kant, p. 31] [↗](note:n#quote=a)');
      expect(withoutQuoteLinks(block), '> “not everyone could follow” [@kant, p. 31]');
      expect(quoteBlock(quote), startsWith('> “not everyone could follow” (Kant, p. 31)'));
    });

    test('it is used while its words stand there, under their heading', () {
      expect(isUsed(quote, plainQuote(document)), isTrue);
      expect(isUsed(quote, plainQuote('# Is lying permitted?')), isFalse);
      expect(headingOfQuote(quote, document), 'An objection');
      expect([for (final h in headingsOf(document)) h.title], ['Is lying permitted?', 'An objection']);
    });
  });

  group('putting a quote in', () {
    const quote = Quote(noteId: 'n', marks: [QuoteMark(page: 4, rect: Rect.zero, color: 1)], text: 'not everyone could follow', pageLabel: '31', anchor: 'k:4:0,0,1,1', fileName: 'Kant.pdf');
    const document = '# One\n\nFirst.\n\n# Two\n\nSecond.\n';

    test('under a heading it goes before the next one, and is used until it is taken out again', () {
      final all = insertParagraph(document, quoteBlock(quote, key: 'kant'), at: sectionEnd(document, 'One'));
      expect(all, startsWith('# One\n\nFirst.\n\n> “not everyone could follow” [@kant, p. 31]'));
      expect(all, endsWith('\n\n# Two\n\nSecond.\n'));
      expect(headingOfQuote(quote, all), 'One');
      expect(isUsed(quote, plainQuote(document)), isFalse); // (as after undo)
    });

    test('at a place it goes after that paragraph; with none, at the end', () {
      expect(insertParagraph(document, 'Q', at: paragraphEnd(document, document.indexOf('First'))), '# One\n\nFirst.\n\nQ\n\n# Two\n\nSecond.\n');
      expect(insertParagraph(document, 'Q'), '# One\n\nFirst.\n\n# Two\n\nSecond.\n\nQ\n');
      expect(insertParagraph('', 'Q'), 'Q\n');
    });

    test('its place is found by file and page after the pages were moved', () {
      final table = NotePdfs(const [NotePdf(name: 'a.pdf', path: 'a', sha256: 'k', pages: 9)], const [PdfPageRef.blank(), PdfPageRef(0, 4)]);
      expect(pageOfAnchor(quote.anchor, table), 1);
      expect(pageOfAnchor(quote.anchor, null), 4);
      expect(pageOfAnchor('other:1:0,0,1,1', table), isNull);
    });
  });
}
