import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/learning_repository.dart';
import 'package:notes/pdf/question_split.dart';
import 'package:notes/review/mastery.dart';
import 'package:notes/review/mastery_repository.dart';
import 'package:notes/review/problem_sheet.dart';
import 'package:notes/review/study_material.dart';
import 'package:notes/review/unsolved_problems.dart';
import 'package:notes/screens/problem_parts.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  test('a sheet with a solved and a failed problem changes the recall of its places, and only the failed one is offered', () async {
    final dir = await Directory.systemTemp.createTemp('sheetm');
    final db = await AppDatabase.open(path: '${dir.path}/a.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('notes', {'id': 'sheet', 'title': 'Sheet 4', 'created_at': now, 'updated_at': now});
    final sheets = ProblemSheetRepository(LearningRepository(db)), log = MasteryRepository(db);
    await sheets.mark('sheet', const SheetSplit([SheetCut(page: 0, y: 0.1, label: '1'), SheetCut(page: 0, y: 0.5, label: '2')], recognised: true), 1);
    var problems = (await sheets.of('sheet'))!.problems;
    await sheets.setPlaces('sheet', problems[0], const [Place('lecture', 1)]);
    await sheets.setPlaces('sheet', problems[1], const [Place('lecture', 3)]);
    problems = (await sheets.of('sheet'))!.problems;
    await sheets.record('sheet', problems[0], ProblemResult.right, log);
    await sheets.record('sheet', problems[1], ProblemResult.wrong, log);

    final index = MasteryIndex.of(const [], await log.all());
    final when = DateTime.now().add(const Duration(minutes: 1));
    final good = index.recallAt(const [Place('lecture', 1)], when).recall!, bad = index.recallAt(const [Place('lecture', 3)], when).recall!;
    expect(good, greaterThan(weakRecall));
    expect(bad, lessThan(weakRecall));

    final offered = await unsolvedProblems(sheets);
    expect([for (final u in offered) u.problem.label], ['2']);
    final part = problemPart(offered.single, 'Sheet 4');
    expect(part.noteId, 'lecture');
    expect(part.fromPage, 3);
    expect(index.forUnit(part, when).recall, bad);
    expect(part.edited, isTrue);
    expect(part, isA<StudyUnit>());
  });
}
