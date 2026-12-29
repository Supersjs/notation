import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/concept_repository.dart';
import 'package:notes/data/database_schema.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/graph/concept_model.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/temp_dir.dart';

const _tables = ['concept_mentions', 'concept_relations', 'concept_state', 'concept_same', 'concept_wrong'];

void main() {
  setUpAll(AppDatabase.initFfi);

  late Database db;
  late NoteRepository notes;
  late ConceptRepository concepts;
  setUp(() async {
    db = await AppDatabase.open(path: inMemoryDatabasePath);
    for (final t in [..._tables, 'notes']) {
      await db.delete(t);
    }
    notes = NoteRepository(db);
    concepts = ConceptRepository(db);
  });

  Future<String> noteWith(List<String> names) async {
    final id = await notes.createNote(title: 'n');
    await concepts.replaceNote(id, 1, 'lexical', 'c1', [
      for (final n in names) ConceptMention(noteId: id, page: 0, name: n, definition: 'd', quote: 'q', vector: Float32List.fromList([1, 0])),
    ], [
      ConceptRelationRow(noteId: id, page: 0, from: names.first, kind: ConceptRelation.partOf, to: names.last, quote: 'q'),
    ]);
    return id;
  }

  test('what was read of a note is read back, and replaced as a whole', () async {
    final id = await noteWith(['Heap', 'Tree']);
    expect(await concepts.state(id), (textHash: 1, model: 'lexical', extractor: 'c1'));
    final mention = (await concepts.allMentions()).first;
    expect((mention.name, mention.page, mention.definition), ('Heap', 0, 'd'));
    expect(mention.vector, [1.0, 0.0]);
    expect((await concepts.allRelations()).single.kind, ConceptRelation.partOf);
    await concepts.replaceNote(id, 2, 'lexical', 'c1', const [], const []);
    expect(await concepts.mentionCount(id), 0);
    expect(await concepts.allRelations(), isEmpty);
  });

  test('notes in the trash are not read, and a locked one is not written', () async {
    final id = await noteWith(['Heap', 'Tree']);
    await db.update('notes', {'deleted_at': 1}, where: 'id = ?', whereArgs: [id]);
    expect(await concepts.allMentions(), isEmpty);
    expect(await concepts.allRelations(), isEmpty);
    final locked = await notes.createNote(title: 'l');
    await db.update('notes', {'lock_mode': 1}, where: 'id = ?', whereArgs: [locked]);
    await concepts.replaceNote(locked, 1, 'lexical', 'c1', [ConceptMention(noteId: locked, name: 'Secret')], const []);
    expect(await concepts.mentionCount(locked), 0);
    expect(await concepts.state(locked), isNull);
  });

  test('locking a note takes out all that was read from it, and every kept answer with a name only it used', () async {
    final secret = await noteWith(['Heap', 'Secret plan']);
    await noteWith(['Heap', 'Tree']);
    await concepts.keepAnswers([ConceptAnswer('secret plan', '', 'heap', '', false), ConceptAnswer('tree', '', 'heap', '', false), ConceptAnswer('heap', '', 'nowhere', '', true)]);
    expect((await concepts.answers()).map((a) => (a.nameA, a.nameB)), [('heap', 'secret plan'), ('heap', 'tree')]);
    await notes.locks.purgeContent(secret);
    expect(await concepts.mentionCount(secret), 0);
    expect(await concepts.state(secret), isNull);
    expect(await db.query('concept_relations', where: 'note_id = ?', whereArgs: [secret]), isEmpty);
    expect((await concepts.answers()).map((a) => (a.nameA, a.nameB)), [('heap', 'tree')]);
  });

  test('a relation taken out is kept while notes mention both names, and goes with the lock or the deletion', () async {
    final secret = await noteWith(['Heap', 'Secret plan']);
    final open = await noteWith(['Heap', 'Tree']);
    ConceptWrong wrong(String to) => (from: 'heap', fromScope: '', kind: ConceptRelation.partOf, to: to, toScope: '');
    for (final to in ['tree', 'secret plan', 'nowhere']) {
      await concepts.setWrong(wrong(to), true);
    }
    expect(await concepts.wrong(), [wrong('secret plan'), wrong('tree')]);
    await notes.locks.purgeContent(secret);
    expect(await concepts.wrong(), [wrong('tree')]);
    expect(await concepts.isWrong(wrong('tree')), isTrue);
    await concepts.setWrong(wrong('tree'), false);
    expect(await concepts.wrong(), isEmpty);
    await concepts.setWrong(wrong('tree'), true);
    await notes.deleteNote(open);
    expect(await concepts.wrong(), isEmpty);
  });

  test('deleting a note for good takes the answers with names only it used with it', () async {
    final gone = await noteWith(['Heap', 'Old plan']);
    await noteWith(['Heap', 'Tree']);
    await concepts.keepAnswers([ConceptAnswer('old plan', '', 'heap', '', false), ConceptAnswer('tree', '', 'heap', '', false)]);
    await notes.deleteNote(gone);
    expect(await concepts.mentionCount(gone), 0);
    expect((await concepts.answers()).map((a) => (a.nameA, a.nameB)), [('heap', 'tree')]);
  });

  test('a database of version 91 gets the tables', () async {
    final dir = await Directory.systemTemp.createTemp('concept_schema_');
    addTearDown(() => deleteTree(dir));
    final path = '${dir.path}/old.db';
    await (await AppDatabase.open(path: path)).close();
    final raw = await databaseFactory.openDatabase(path);
    for (final t in _tables) {
      await raw.execute('DROP TABLE $t');
    }
    await raw.execute('PRAGMA user_version = 91');
    await raw.close();
    final upgraded = await AppDatabase.open(path: path);
    addTearDown(upgraded.close);
    for (final t in _tables) {
      expect(await upgraded.query(t), isEmpty);
    }
    expect((await upgraded.rawQuery('PRAGMA user_version')).single.values.single, schemaVersion);
  });
}
