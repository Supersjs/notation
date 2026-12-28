import 'package:flutter_test/flutter_test.dart';
import 'package:notes/editor/rich_text_controller.dart';
import 'package:notes/extensions/extension_host.dart';
import 'package:notes/extensions/note_format.dart';
import 'package:notes/models/rich_text.dart';

const _note = '# Databases\n\n## Joins\nA join combines rows.\nA **left join** keeps every row.\n\n## Keys\nA key names each row. It is never empty.\n\n## Views\nA stored query.';

RichInlineTextController _text([String text = _note]) => RichInlineTextController()..text = text;

void main() {
  test('a line moves down and up, in one step and without leaving an empty line', () {
    final c = _text();
    expect(moveNoteText([c], 'A left join keeps every row.', after: 'A key names'), isTrue);
    expect(c.text, '# Databases\n\n## Joins\nA join combines rows.\n\n## Keys\nA key names each row. It is never empty.\nA **left join** keeps every row.\n\n## Views\nA stored query.');
    expect(moveNoteText([c], 'A **left join** keeps every row.', after: 'A join combines'), isTrue);
    expect(c.text, _note);
  });

  test('a heading takes its whole section along', () {
    final c = _text();
    moveNoteText([c], '## Views', before: 'Joins');
    expect(c.text, '# Databases\n\n## Views\nA stored query.\n\n## Joins\nA join combines rows.\nA **left join** keeps every row.\n\n## Keys\nA key names each row. It is never empty.');
    moveNoteText([c], 'Views', after: '## Keys');
    expect(c.text, _note);
    moveNoteText([c], 'Joins', atEnd: true);
    expect(c.text, '# Databases\n\n## Keys\nA key names each row. It is never empty.\n\n## Views\nA stored query.\n\n## Joins\nA join combines rows.\nA **left join** keeps every row.');
  });

  test('a sentence of a line moves alone, a few words stand for their line', () {
    final c = _text();
    moveNoteText([c], 'It is never empty.', after: 'A stored query');
    expect(c.text, endsWith('## Keys\nA key names each row.\n\n## Views\nA stored query.\nIt is never empty.'));
    final d = _text();
    moveNoteText([d], 'left join', before: 'A join combines');
    expect(d.text, contains('## Joins\nA **left join** keeps every row.\nA join combines rows.\n\n## Keys'));
  });

  test('a place that is not there, or is in the text itself, costs nothing', () {
    final c = _text();
    expect(() => moveNoteText([c], 'A stored query.', after: 'nowhere at all'), throwsA(isA<TextNotFound>()));
    expect(() => moveNoteText([c], 'Not in the note either', after: 'Keys'), throwsA(isA<TextNotFound>()));
    expect(() => moveNoteText([c], '## Joins', after: 'A join combines'), throwsA(isA<ExtensionError>().having((e) => e.message, 'message', contains('outside'))));
    expect(moveNoteText([c], 'A stored query.', after: '## Views'), isFalse, reason: 'it stands there already');
    expect(c.text, _note);
  });

  test('the text keeps its formatting and does not take that of its new neighbour', () {
    final c = _text('One\nTwo\nThree');
    c.attributes.addAll([TextSpanAttribute(start: 0, end: 3, type: AttributeType.underline), TextSpanAttribute(start: 8, end: 13, type: AttributeType.color, value: '#D32F2F')]);
    moveNoteText([c], 'One', after: 'Three');
    expect(c.text, 'Two\nThree\nOne');
    expect({for (final a in c.attributes) a.type: c.text.substring(a.start, a.end)}, {AttributeType.underline: 'One', AttributeType.color: 'Three'});
  });

  test('a new section has an empty line around it, as the others have', () {
    final c = _text();
    insertNoteText([c], '## Normal forms\nThree of them.', after: '## Keys');
    expect(c.text, contains('It is never empty.\n\n## Normal forms\nThree of them.\n\n## Views'));
    insertNoteText([c], '## Before', before: '## Joins');
    expect(c.text, contains('# Databases\n\n## Before\n\n## Joins'));
  });

  test('text moves from one text of the note to another', () {
    final a = _text('Alpha\nBeta'), b = _text('Gamma');
    moveNoteText([a, b], 'Beta', after: 'Gamma');
    expect([a.text, b.text], ['Alpha', 'Gamma\nBeta']);
  });

  test('a deleted line leaves no empty line, words in a line only themselves', () {
    final c = _text();
    replaceNoteText([c], 'A **left join** keeps every row.', '');
    expect(c.text, contains('A join combines rows.\n\n## Keys'));
    replaceNoteText([c], ' It is never empty.', '');
    expect(c.text, contains('A key names each row.\n\n## Views'));
  });

  test('where a text stands is told with its section and the lines around it', () {
    expect(placeOfNoteText([_text()], 'A **left join** keeps every row.'), '## Joins\n...\nA join combines rows.\nA **left join** keeps every row.\n(end)'.replaceFirst('(end)', '## Keys'));
    expect(placeOfNoteText([_text()], 'A stored query.'), '## Views\nA stored query.\n(end)');
    expect(placeOfNoteText([_text()], 'not there'), '');
  });
}
