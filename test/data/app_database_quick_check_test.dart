import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/temp_dir.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('db_quick_check_');
  });

  tearDown(() => deleteTree(dir));

  test('open throws StateError when PRAGMA quick_check(1) detects corruption and reports pre-upgrade copy', () async {
    final dbPath = p.join(dir.path, 'notes.db');
    final db = await AppDatabase.open(path: dbPath);
    for (var i = 0; i < 40; i++) {
      await db.insert('notes', {
        'id': 'n$i',
        'title': 'Note $i ${'x' * 200}',
        'created_at': i,
        'updated_at': i,
      });
    }
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.close();

    // Corrupt a data page near the end of the file (leaving header and sqlite_master intact so open succeeds).
    final file = File(dbPath);
    final bytes = await file.readAsBytes();
    const pageSize = 4096;
    expect(bytes.length, greaterThanOrEqualTo(pageSize * 3));
    for (var i = bytes.length - pageSize; i < bytes.length; i++) {
      bytes[i] = 0xAA;
    }
    await file.writeAsBytes(bytes, flush: true);

    await expectLater(
      AppDatabase.open(path: dbPath),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        allOf(contains('quick_check'), contains('No pre-upgrade copy')),
      )),
    );

    final backup = File('$dbPath.before-upgrade')..writeAsStringSync('backup');
    expect(backup.existsSync(), isTrue);

    await expectLater(
      AppDatabase.open(path: dbPath),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        allOf(contains('quick_check'), contains('A pre-upgrade copy exists')),
      )),
    );
  });
}
