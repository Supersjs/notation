import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/text_provider.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/graph/concept_extractor.dart';
import 'package:notes/graph/concept_model.dart';
import 'package:notes/graph/fact_extractor.dart';
import 'package:notes/models/canvas_models.dart';

import 'fact_writer_fake.dart';
import 'support/temp_dir.dart';

const _heap = 'A heap is a binary tree in which every parent is at least as large as its children.';
const _answer = 'C | Heap | concept | A tree with the largest element on top. | A heap is a binary tree\n'
    'C | Binary tree | concept | A tree with at most two children per node. | a binary tree in which every parent\n'
    'R | Heap | is a | Binary tree | A heap is a binary tree';

void main() {
  setUpAll(AppDatabase.initFfi);

  test('lines of the answer become concepts and relations; the rest is left out', () {
    final parsed = parseConcepts('''
Here they are:
1. C | Heap | Concept | A tree. | A heap is a tree
- **C** | Sorting | gadget | Putting things in order. | "sorting puts in order"
| C | Stack | term | Last in, first out. | a stack |
C | name | kind | one-sentence definition | quote
C | Too few | concept | parts
C | This is a whole sentence that no index of any book would ever list | concept | x | y
R | Heap | is_a | Tree | q
R | Heap | Is A | Tree | q
R | Heap | prerequisite | Tree | q
R | Heap | prerequisite of | Tree | q
R | Heap | frobnicates | Tree | q
R | from | relation | to | quote
''');
    expect(parsed.concepts.map((c) => (c.name, c.kind)), [('Heap', ConceptKind.concept), ('Sorting', ConceptKind.concept), ('Stack', ConceptKind.term)]);
    expect(parsed.concepts[1].quote, 'sorting puts in order');
    expect(parsed.relations.map((r) => (r.from, r.relation, r.to)), [
      ('Heap', ConceptRelation.isA, 'Tree'),
      ('Heap', ConceptRelation.isA, 'Tree'),
      ('Heap', ConceptRelation.requires, 'Tree'),
      ('Tree', ConceptRelation.requires, 'Heap'),
      ('Heap', ConceptRelation.relatedTo, 'Tree'),
    ]);
  });

  const pieces = <ConceptPiece>[
    (text: 'Sorting puts the things of a list in an order.', page: 0),
    (text: _heap, page: 1),
    (text: 'Heaps are used for priority queues.', page: 2),
  ];

  test('a quote must be in the window, misread letters aside, and gives its page', () {
    final finder = QuoteFinder(pieces);
    expect(finder.find('every parent is at least as large')?.page, 1);
    expect(finder.find('A hcap is a binarv tree')?.page, 1);
    expect(finder.find('used for priority queues')?.page, 2);
    expect(finder.find('a list in an order')?.page, 0);
    expect(finder.find('heaps were invented by Williams in 1964'), isNull);
    expect(finder.find('the'), isNull);
    expect(finder.find(''), isNull);
  });

  test('only what the text shows is kept, and relations only between concepts of the note', () {
    final kept = gateConcepts('n', [
      (
        pieces: pieces,
        answer: parseConcepts('''
$_answer
C | Fibonacci heap | concept | Invented. | Fibonacci heaps have amortised bounds
R | Heap | used for | Priority queue | Heaps are used for priority queues
R | Heap | related to | Dijkstra | Heaps are used for priority queues
R | Heap | is a | Heaps | Heaps are used for priority queues
'''),
      ),
    ]);
    expect(kept.mentions.map((m) => (m.name, m.page, m.definition.isEmpty)), [('Heap', 1, false), ('Binary tree', 1, false), ('Priority queue', 2, true)]);
    expect(kept.relations.map((r) => (r.from, r.kind, r.to, r.page)), [('Heap', ConceptRelation.isA, 'Binary tree', 1), ('Heap', ConceptRelation.usedFor, 'Priority queue', 2)]);
  });

  Future<(NoteRepository, String)> noteWith(String line) async {
    final dir = await Directory.systemTemp.createTemp('concepts_');
    addTearDown(() => deleteTree(dir));
    final repo = NoteRepository(await AppDatabase.open(path: '${dir.path}/n.db'));
    final id = await repo.createNote(title: 'Algorithms');
    await _write(repo, id, line);
    return (repo, id);
  }

  test('an unchanged note asks nothing; a cancelled or failed run keeps what was there', () async {
    final (repo, id) = await noteWith(_heap);
    final writer = FactWriter()..answer = (_) => _answer;
    final extractor = ConceptExtractor(repo, const LexicalEmbedder(), ai: factWriterService(writer));
    expect(await extractor.extract(id), 2);
    expect(await extractor.extract(id), 2);
    expect(writer.calls, 1);
    final read = await extractor.concepts.state(id);
    expect(await extractor.concepts.allRelations(), hasLength(1));

    await _write(repo, id, '$_heap Heaps are used for priority queues.');
    final cancel = AiCancel();
    writer.answer = (_) {
      cancel.cancel();
      return 'C | Priority queue | concept | A queue. | used for priority queues';
    };
    await extractor.extract(id, cancel: cancel);
    expect((await extractor.concepts.allMentions()).map((m) => m.name), ['Heap', 'Binary tree']);
    expect(await extractor.concepts.state(id), read);

    writer.answer = (_) => throw StateError('the service is down');
    await expectLater(extractor.extract(id), throwsStateError);
    writer.answer = (_) => 'Sorry, I cannot.';
    expect(await extractor.extract(id), 0);
    expect((await extractor.concepts.allMentions()).map((m) => m.name), ['Heap', 'Binary tree']);
    expect(await extractor.concepts.state(id), read);
  });
}

Future<void> _write(NoteRepository repo, String id, String line) async {
  final n = (await repo.loadNote(id))!;
  n.textBoxes[0] = [TextBoxWidgetModel(id: 'b', position: const Offset(10, 10), initialText: line)];
  await repo.saveNote(n);
}
