import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/ai_service.dart';
import 'package:notes/ai/note_knowledge.dart';
import 'package:notes/ai/reading_agent.dart';
import 'package:notes/ai/scoped_api.dart';
import 'package:notes/automations/note_sorter.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/concept_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/data/task_repository.dart';
import 'package:notes/graph/concept_answer.dart';
import 'package:notes/graph/concept_index.dart';
import 'package:notes/graph/concept_model.dart';
import 'package:notes/mcp/mcp_notes.dart';
import 'package:notes/models/canvas_models.dart';
import 'package:notes/review/review_agent_api.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_model.dart';
import 'support/temp_dir.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  late Directory dir;
  late Database db;
  late NoteRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('concepts');
    db = await AppDatabase.open(path: '${dir.path}/notes.db');
    repo = NoteRepository(db);
  });
  tearDown(() async {
    ConceptIndex.of(repo).clear();
    await db.close();
    await deleteTree(dir);
  });

  Future<String> note(String title, String text) async {
    final id = await repo.createNote(title: title);
    final n = (await repo.loadNote(id))!;
    n.textBoxes[0] = [TextBoxWidgetModel(id: title, position: const Offset(10, 10), initialText: text)];
    await repo.saveNote(n);
    return id;
  }

  Future<void> keep(String id, List<(String, String)> mentions, [List<(String, ConceptRelation, String, String)> relations = const []]) => ConceptRepository(db).replaceNote(id, 0, 'lexical', 'c1', [
        for (final (name, definition) in mentions) ConceptMention(noteId: id, page: 0, name: name, definition: definition, quote: 'quote of $name in $id'.replaceAll(id, definition.contains('HIDDEN') ? 'HIDDEN' : 'it')),
      ], [
        for (final (from, kind, to, quote) in relations) ConceptRelationRow(noteId: id, page: 0, from: from, kind: kind, to: to, quote: quote),
      ]);

  /// An open note and a second one that alone states a definition, an alias and two relations.
  Future<(String, String)> two() async {
    final a = await note('Allowed', 'Mitochondria make ATP. Glucose is a sugar.');
    final b = await note('HIDDENTITLE', 'HIDDENBODY');
    await keep(a, [('Mitochondrion', 'Makes the energy of a cell.'), ('ATP', ''), ('Glucose', '')], [('Mitochondrion', ConceptRelation.usedFor, 'ATP', 'mitochondria make ATP')]);
    await keep(b, [('Mitochondrion (MITO)', ''), ('ATP', 'HIDDENDEFINITION of the molecule.'), ('Glycolysis', 'HIDDENDEFINITION of the pathway.')],
        [('ATP', ConceptRelation.requires, 'Glycolysis', 'HIDDENQUOTE one'), ('Glycolysis', ConceptRelation.requires, 'Glucose', 'HIDDENQUOTE two')]);
    return (a, b);
  }

  Future<String> look(String name, {String? to, Set<String>? only}) async => (await conceptAnswer(repo, name, to: to, only: only)).text;

  /// Nothing that only the second note states is in [text] (the name that was asked for is echoed, so it is not looked for).
  void expectNothingHidden(String text) {
    for (final secret in ['HIDDEN', 'MITO)', 'Also written: MITO', 'requires']) {
      expect(text, isNot(contains(secret)), reason: text);
    }
  }

  Future<void> expectHidden({Set<String>? only}) async {
    for (final name in ['ATP', 'Mitochondrion', 'Glucose']) {
      expectNothingHidden(await look(name, only: only));
    }
    expect(await look('MITO', only: only), contains('No concept called "MITO"'));
    final unknown = await look('Glycolysis', only: only);
    expect(unknown, contains('No concept called "Glycolysis"'));
    expect(unknown, isNot(contains('"Glycolysis",')));
    expectNothingHidden(await look('Glycolisis', only: only));
    final path = await look('Mitochondrion', to: 'Glucose', only: only);
    expect(path, contains('No chain of relations between Mitochondrion and Glucose'));
    expectNothingHidden(path);
  }

  test('with both notes there: definition, alias, relations, places and the chain between two', () async {
    await two();
    final atp = await look('ATP');
    expect(atp, contains('read from the notes by an AI model'));
    expect(atp, contains('HIDDENDEFINITION of the molecule. [HIDDENTITLE - Page 1]'));
    expect(atp, contains('Mitochondrion is used for ATP [Allowed - Page 1]'));
    expect(atp, contains('ATP requires Glycolysis'));
    expect(await look('MITO'), contains('Concept: Mitochondrion'));
    final path = await look('mito', to: 'glucose');
    expect(path, contains('1. Mitochondrion is used for ATP'));
    expect(path, contains('2. ATP requires Glycolysis'));
    expect(path, contains('3. Glycolysis requires Glucose'));
    expect(await look('Glycolisis'), contains('"Glycolysis"'));
  });

  test('a locked note states nothing', () async {
    final (_, b) = await two();
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [b]);
    await expectHidden();
  });

  test('a note in the trash states nothing', () async {
    final (_, b) = await two();
    await repo.trashNote(b);
    await expectHidden();
  });

  test('a note outside the sources states nothing', () async {
    final (a, _) = await two();
    expect(await look('ATP'), contains('HIDDEN')); // (what is kept for all notes is not what the limit is given)
    await expectHidden(only: {a});
    expect(await ConceptIndex.of(repo).hasData(only: {'another'}), isFalse);
    expect(await look('ATP', only: {}), 'No concepts have been read from these notes.');
  });

  test('a note locked or trashed while the index is kept is gone at the next look-up', () async {
    final (_, b) = await two();
    expect(await look('ATP'), contains('HIDDEN'));
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [b]);
    await expectHidden();
    await db.update('notes', {'lock_mode': 0}, where: 'id = ?', whereArgs: [b]);
    expect(await look('ATP'), contains('HIDDEN'));
    await repo.trashNote(b);
    await expectHidden();
  });

  test('nothing is made without concept data', () async {
    await note('Plain', 'text');
    expect(await ConceptIndex.of(repo).hasData(), isFalse);
    expect(await ConceptIndex.of(repo).data(), isNull);
  });

  test('the limited tools pass the limit on, and report only what may be seen', () async {
    final (a, b) = await two();
    final inner = ReviewAgentApi(repo, TaskRepository(db));
    final seen = <String>{};
    inner.onNoteGiven = seen.add;
    final api = ScopedNotesApi(inner, {a});
    expect(await api.hasConcepts(), isTrue);
    expectNothingHidden(await api.concept('ATP'));
    expectNothingHidden(await api.concept('ATP', only: {a, b}));
    expect(seen, {a});
    expect(await ScopedNotesApi(inner, {'another'}).hasConcepts(), isFalse);
  });

  test('agents outside the app: listed with data only, never a locked note', () async {
    final mcp = McpNotes(repository: repo, tasks: TaskRepository(db));
    final tool = mcp.tools.firstWhere((t) => t.name == 'get_concept');
    expect(await tool.listed!(), isFalse);
    final (_, b) = await two();
    expect(await tool.listed!(), isTrue);
    expect(await tool.run({'name': 'ATP'}), contains('HIDDEN'));
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [b]);
    expectNothingHidden(await tool.run({'name': 'ATP'}));
  });

  test('the assistant that only reads is offered the tool only when there is concept data', () async {
    final model = FakeModel('Done.');
    Future<String> asked() async {
      await runReadingAgent(AiService(providers: [model]), api: ReviewAgentApi(repo, TaskRepository(db)), system: 's', request: 'r');
      return model.prompts.last.system;
    }

    expect(await asked(), isNot(contains('notes.concept')));
    await two();
    expect(await asked(), contains('notes.concept'));
  });

  group('the search of the notes', () {
    Future<(String, String)> library() async {
      final a = await note('Alpha', 'Heapsort sorts an array by building a heap first.');
      final b = await note('Beta', 'A binary tree stored in an array keeps each parent above its children.');
      await note('Gamma', 'Baking bread takes flour and water.');
      await keep(a, [('Heapsort', 'A way to sort.'), ('Heap', '')], [('Heapsort', ConceptRelation.requires, 'Heap', 'building a heap first')]);
      await keep(b, [('Heap', ''), ('Binary tree', 'A tree with two children at most.')], [('Heap', ConceptRelation.isA, 'Binary tree', 'stored in an array')]);
      return (a, b);
    }

    NoteKnowledge knowledge({bool boost = false}) {
      const none = NoEmbedder();
      return NoteKnowledge(repo, none, NoteSorter(repo, none, ready: () => false), ready: () => false, conceptBoost: boost);
    }

    const question = 'What do I need to know before heapsort?';
    List<(String, String)> said(Retrieval r) => [for (final p in r.passages) (p.noteId, p.text)];

    test('off, as it is; on, a connecting question also reaches the page the relations lead to, and says how', () async {
      final (a, b) = await library();
      final off = await knowledge().retrieve(question, relevant: true);
      expect({for (final p in off.passages) p.noteId}, {a});
      expect(off.connections, isEmpty);
      final on = await knowledge(boost: true).retrieve(question, relevant: true);
      expect({for (final p in on.passages) p.noteId}, {a, b});
      expect(on.render(3500), contains('- Heapsort requires Heap [Alpha - Page 1]'));
      // (a tenth of the room is not enough for any: then nothing is said about them)
      expect(on.render(200), isNot(contains('requires')));
    });

    test('any other question is answered the same with the boost on', () async {
      await library();
      const other = 'Where is the array of heapsort?';
      final off = await knowledge().retrieve(other, relevant: true);
      final on = await knowledge(boost: true).retrieve(other, relevant: true);
      expect(said(on), said(off));
      expect(on.connections, isEmpty);
    });

    test('a locked note is not reached and its relations are not told', () async {
      final (a, b) = await library();
      await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [b]);
      final on = await knowledge(boost: true).retrieve(question, relevant: true);
      expect({for (final p in on.passages) p.noteId}, {a});
      expect(on.render(3500), isNot(contains('Binary tree')));
    });

    test('a note outside the sources is not reached either', () async {
      final (a, _) = await library();
      final on = await knowledge(boost: true).retrieve(question, relevant: true, only: {a});
      expect({for (final p in on.passages) p.noteId}, {a});
      expect(on.render(3500), isNot(contains('Binary tree')));
    });
  });
}
