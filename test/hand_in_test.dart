import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/review/course.dart';
import 'package:notes/review/deadlines.dart';
import 'package:notes/review/grades.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('a part handed in leaves what is due, also after the course is saved again, and can be taken back', () async {
    final dir = await Directory.systemTemp.createTemp('handin');
    final db = await AppDatabase.open(path: '${dir.path}/a.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final settings = SettingsRepository(db);
    final courses = CourseRepository(settings);
    final course = Course(folderId: 'f', parts: [Assessment(id: 's4', name: 'Sheet 4', kind: 'assignment', due: DateTime(2026, 12, 28))]);
    await courses.save(course);
    await courses.markHandedIn('f', 's4');
    expect(deadlinesOf(courses.courses.values), isEmpty);
    expect(courses.of('f')!.upcoming(DateTime(2026, 12, 1)), isEmpty);
    // (as a version that knows nothing of it saves the course)
    await courses.save(course);
    expect(deadlinesOf(courses.courses.values), isEmpty);
    final again = CourseRepository(settings);
    await again.load();
    expect(again.of('f')!.handedIn, {'s4'});
    await again.markHandedIn('f', 's4', handedIn: false);
    expect(deadlinesOf(again.courses.values).length, 1);
    await courses.load();
    expect(courses.of('f')!.handedIn, isEmpty);
  });
}
