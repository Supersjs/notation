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

  test('a line moved before a heading, and a section moved to the start, stand where they belong', () {
    final c = _text(note);
    moveNoteText([c], 'A stored query.', before: '## Views');
    expect(c.text, '# Week 4\n\n## Joins\nTwo tables.\n\nA stored query.\n\n## Views');
    const intro = '# Week 4\nNotes of the lecture.\n\n## Joins\nTwo tables.\n\n## Views\nA stored query.';
    const first = '# Week 4\nNotes of the lecture.\n\n## Views\nA stored query.\n\n## Joins\nTwo tables.';
    final d = _text(intro);
    moveNoteText([d], '## Views', atStart: true);
    expect(d.text, first);
    final e = _text(intro);
    moveNoteText([e], '## Views', after: '# Week 4');
    expect(e.text, first);
    final f = _text(intro);
    insertNoteText([f], '## Keys\nThey name rows.', after: 'Week 4');
    expect(f.text, startsWith('# Week 4\nNotes of the lecture.\n\n## Keys\nThey name rows.\n\n## Joins'));
    // (a line goes right below the title, and one without a heading to the very start)
    insertNoteText([f], ' Read by Friday.', after: '# Week 4');
    expect(f.text, startsWith('# Week 4\nRead by Friday.\nNotes'));
  });

  test('lines deleted everywhere leave no empty lines, and words in a line go alone', () {
    final c = _text('- one\ntodo\n- two\ntodo\nend');
    expect(replaceNoteText([c], 'todo', '', all: true), 2);
    expect(c.text, '- one\n- two\nend');
    final d = _text('a very very old text');
    expect(replaceNoteText([d], 'very ', '', all: true), 2);
    expect(d.text, 'a old text');
  });

  test('text at the end goes on with the list that is there, anything else stands apart', () {
    expect(gapAtEnd('', 'x'), '');
    expect(gapAtEnd('A.\n\n- one\n- two', '- three'), '\n');
    expect(gapAtEnd('- one\n- two\n', '- three'), '');
    expect(gapAtEnd('- [ ] one', '- [ ] two'), '\n');
    expect(gapAtEnd('1. one\n2. two', '3. three'), '\n');
    expect(gapAtEnd('- one', '1. one'), '\n\n');
    expect(gapAtEnd('Unité 3\nla maison = house\nle jardin = garden', 'le toit = roof'), '\n');
    expect(gapAtEnd('Unité 3\nla maison = house\nle jardin = garden', '## Verbs'), '\n\n');
    expect(gapAtEnd('Unité 3\nla fenêtre = ?\nla cuisine = ?\nle jardin = garden', 'le toit = roof'), '\n');
    expect(gapAtEnd('Who came?\nWhy so late?\nWhat now?', 'Nobody knows'), '\n\n');
    expect(gapAtEnd('A join combines the rows.\nA key names each row.\nIt is never empty.', 'An index is fast.'), '\n\n');
    expect(gapAtEnd('- one\n- two\n\n', '- three'), '');
    expect(gapAtEnd('- one', 'A sentence.'), '\n\n');
  });
}
