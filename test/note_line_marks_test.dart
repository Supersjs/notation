import 'package:flutter_test/flutter_test.dart';
import 'package:notes/editor/rich_text_controller.dart';
import 'package:notes/extensions/note_format.dart';

RichInlineTextController _text(String text) => RichInlineTextController()..text = text;

void main() {
  const note = '# Week 4\n\n## Joins\nTwo tables.\n\n## Views\nA stored query.';

  test('a section quoted with a line break the note does not end with goes whole, its heading mark too', () {
    final c = _text(note);
    expect(replaceNoteText([c], '## Views\nA stored query.\n', ''), 1);
    expect(c.text, '# Week 4\n\n## Joins\nTwo tables.');
  });

  test('a section in the middle leaves one empty line, quoted with its line breaks or not', () {
    for (final find in ['## Joins\nTwo tables.', '## Joins\nTwo tables.\n', '## Joins\nTwo tables.\n\n', '\n## Joins\nTwo tables.\n']) {
      final c = _text(note);
      replaceNoteText([c], find, '');
      expect(c.text, '# Week 4\n\n## Views\nA stored query.', reason: find);
    }
  });

  test('a quote with a mark that is not quite that of the line replaces the mark with it', () {
    final c = _text('### Keys\n* milk\nend');
    replaceNoteText([c], '## keys', '## Doors');
    replaceNoteText([c], '- Milk', '- bread');
    expect(c.text, '## Doors\n- bread\nend');
    // (words quoted without a mark leave it alone)
    replaceNoteText([c], 'doors', 'Windows');
    expect(c.text, '## Windows\n- bread\nend');
  });

  test('line breaks written around a new line do not tear a list apart', () {
    final c = _text('1. one\n2. two\n\nend');
    insertNoteText([c], '\n3. three\n', after: '2. two');
    expect(c.text, '1. one\n2. two\n3. three\n\nend');
  });

  test('a line put before a heading stands apart from it, as the sections do', () {
    final c = _text(note);
    insertNoteText([c], 'In short: rows are put together.', before: '## Views');
    expect(c.text, '# Week 4\n\n## Joins\nTwo tables.\n\nIn short: rows are put together.\n\n## Views\nA stored query.');
    final d = _text('one\ntwo');
    insertNoteText([d], 'between', before: 'two');
    expect(d.text, 'one\nbetween\ntwo');
  });
}
