import 'package:flutter_test/flutter_test.dart';
import 'package:notes/markdown/document_export.dart';
import 'package:notes/markdown/latex_export.dart';
import 'package:notes/markdown/markdown_parser.dart';
import 'package:notes/review/quotes.dart';

const _quote = Quote(noteId: 'note-1', marks: [], text: 'not everyone could follow', pageLabel: '31', anchor: 'ab12:30:50,100,300,112', fileName: 'Kant.pdf');

void main() {
  final document = '# Essay\n\n${quoteBlock(_quote, key: 'kant')}\n';

  test('the link back to the place is a link in the app', () {
    final runs = [for (final b in parseMarkdown(document)) ...b.runs];
    expect(runs.where((r) => r.isQuoteLink), hasLength(1));
    expect(runs.firstWhere((r) => r.isQuoteLink).link, 'note:note-1#quote=ab12:30:50,100,300,112');
  });

  test('exports keep the quote and its citation and leave the link out', () {
    final html = documentHtml(document, const []);
    final latex = documentLatex(document, const []).tex;
    for (final out in [html, latex, documentPlainText(document)]) {
      expect(out, contains('not everyone could follow'));
      expect(out, contains('kant'));
      expect(out, isNot(contains('\u2197')));
      expect(out, isNot(contains('note-1')));
    }
    expect(html, contains('<blockquote'));
    expect(latex, contains(r'\begin{quote'));
  });
}
