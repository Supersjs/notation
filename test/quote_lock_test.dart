import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/note_file_service.dart';
import 'package:notes/devicesync/sync_library.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/review/quote_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What was said about quotes that holds words of a note goes into a locked note's block and back (see `LockedStudy`).
void main() {
  setUpAll(AppDatabase.initFfi);

  test('typed words and headings are taken out with the note and come back; sources and colours stay', () async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final repository = NoteRepository(db);
    final store = QuoteStore(repository.settings);
    final id = await repository.createNote(title: 'Diary');
    await store.saveTypedText(id, 'm', 'secret words');
    await store.putUnder(id, ['m'], 'A secret heading');
    await store.saveSource(id, 'sha', 'kant', marks: {'m'});
    await store.saveNames('f', {1: 'Claim'});
    await store.saveTypedText('other', 'm', 'not secret');

    final study = repository.locks.study;
    final block = await study.collect(id);
    expect((block['quotes'] as Map).values, containsAll(['secret words', contains('A secret heading')]));
    expect(await study.record(id, block), isTrue);
    await study.purge(id);
    expect(await store.typedText(id, ['m']), isNull);
    expect(await store.headingsOfNote(id), isEmpty);
    expect(await store.sourceFor(id, 'sha'), 'kant');
    expect(await store.namesOf('f'), {1: 'Claim'});
    expect(await store.typedText('other', ['m']), 'not secret');

    await study.restore(id, block);
    expect(await store.typedText(id, ['m']), 'secret words');
    expect(await store.headingsOfNote(id), {'m': 'A secret heading'});
  });

  test('a sync does not bring the words of a put-away note back', () async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final repository = NoteRepository(db);
    final library = SyncLibrary(db, repository, NoteFileService(repository, supportDirectory: () async => Directory.systemTemp), repository.settings);
    final id = await repository.createNote(title: 'Diary');
    await db.insert('note_locks', {'note_id': id, 'mode': 1, 'salt': Uint8List(16), 'iterations': 1, 'open': 0});
    await library.applySetting(SyncSettingValue('quote_text:$id/m', 'secret words', 1));
    await library.applySetting(SyncSettingValue('quote_headings:$id', '{"m":"x"}', 1));
    await library.applySetting(const SyncSettingValue('quote_text:other/m', 'fine', 1));
    expect(await repository.settings.get('quote_text:$id/m'), isNull);
    expect(await repository.settings.get('quote_headings:$id'), isNull);
    expect(await repository.settings.get('quote_text:other/m'), 'fine');
  });
}
