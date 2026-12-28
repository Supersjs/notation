import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/export/file_dialogs.dart';
import 'package:notes/review/course.dart';
import 'package:notes/review/deadlines.dart';
import 'package:notes/review/grades.dart';
import 'package:notes/screens/problem_strip.dart';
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

  test('only a file that was saved counts, and a part taken away meanwhile is not marked', () async {
    expect(fileWasSaved(null, web: false), isFalse); // (the picker was cancelled)
    expect(fileWasSaved('/tmp/sheet.pdf', web: false), isTrue);
    expect(fileWasSaved(null, web: true), isTrue); // (a browser names no place)

    final dir = await Directory.systemTemp.createTemp('handin');
    final db = await AppDatabase.open(path: '${dir.path}/b.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final settings = SettingsRepository(db);
    final courses = CourseRepository(settings), elsewhere = CourseRepository(settings);
    final part = Assessment(id: 'p1', name: 'Sheet 4', kind: 'assignment', weight: 1, due: DateTime(2030));
    await courses.save(Course(folderId: 'f', parts: [part]));
    // (taken away while the PDF was being made)
    await elsewhere.save(const Course(folderId: 'f'));
    await markPartHandedIn(courses, 'f', 'p1');
    expect(courses.of('f')!.handedIn, isEmpty);
    await elsewhere.save(Course(folderId: 'f', parts: [part]));
    await markPartHandedIn(courses, 'f', 'p1');
    expect(courses.of('f')!.handedIn, {'p1'});
  });

  test('the strip follows the PDF of an open note', () {
    expect(sheetPdfStep(can: true, have: false, marked: false, otherFile: true), SheetPdfStep.open); // (imported into an open note)
    expect(sheetPdfStep(can: false, have: true, marked: true, otherFile: true), SheetPdfStep.drop); // (taken out)
    expect(sheetPdfStep(can: true, have: true, marked: true, otherFile: true), SheetPdfStep.keep); // (pages added to a sheet)
    expect(sheetPdfStep(can: true, have: true, marked: false, otherFile: true), SheetPdfStep.again);
    expect(sheetPdfStep(can: true, have: true, marked: false, otherFile: false), SheetPdfStep.keep);
    expect(sheetPdfStep(can: false, have: false, marked: false, otherFile: false), SheetPdfStep.keep);
  });
}
