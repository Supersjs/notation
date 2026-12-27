import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/open_notes_copy.dart';
import 'package:path/path.dart' as p;

import '../support/temp_dir.dart';

void main() {
  late Directory support;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('open_notes_sweep_');
  });

  tearDown(() => deleteTree(support));

  test('sweep wipes leftover open-notes-* and restore-*.zip files while leaving unrelated files untouched', () async {
    final tmp = await Directory(p.join(support.path, 'backup_tmp')).create(recursive: true);
    final openCopy = File(p.join(tmp.path, 'open-notes-123.db'))..writeAsBytesSync([1, 2, 3, 4]);
    final restoreZip = File(p.join(tmp.path, 'restore-456.zip'))..writeAsBytesSync([5, 6, 7, 8]);
    final keepTxt = File(p.join(tmp.path, 'restore-notes.txt'))..writeAsStringSync('keep');
    final keepOther = File(p.join(tmp.path, 'other.zip'))..writeAsStringSync('keep');
    final outsideZip = File(p.join(support.path, 'restore-999.zip'))..writeAsStringSync('keep');

    await OpenNotesCopy.sweep(support);

    expect(openCopy.existsSync(), isFalse);
    expect(restoreZip.existsSync(), isFalse);
    expect(keepTxt.existsSync(), isTrue);
    expect(keepOther.existsSync(), isTrue);
    expect(outsideZip.existsSync(), isTrue);
  });
}
