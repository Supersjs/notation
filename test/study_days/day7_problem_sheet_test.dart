import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/data/learning_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/data/task_repository.dart';
import 'package:notes/pdf/question_split.dart';
import 'package:notes/review/course.dart';
import 'package:notes/review/mastery.dart';
import 'package:notes/review/mastery_repository.dart';
import 'package:notes/review/problem_sheet.dart';
import 'package:notes/review/study_material.dart';
import 'package:notes/review/study_planner.dart';
import 'package:notes/review/study_progress.dart';
import 'package:notes/review/unsolved_problems.dart';
import 'package:notes/screens/hand_in_dialog.dart';

import '../fake_study_calendar.dart';
import '../support/temp_dir.dart';
import 'study_day.dart';

/// Day 7, a problem sheet from the download to the hand-in: its problems are told apart, each is set beside the lecture it is about,
/// what was right and wrong counts for that part of the study plan, and handing in names what is still open.
void main() {
  setUpAll(AppDatabase.initFfi);

  List<SheetLine> lines(List<String> words) => [for (final (i, text) in words.indexed) SheetLine(text, left: 0.1, top: 0.1 + i * 0.1, right: 0.6, bottom: 0.12 + i * 0.1)];

  testWidgets('Day 7: read the sheet, work on it, and see the lecture part know more', (tester) async {
    screen(tester, const Size(800, 1000));
    late ProblemSheetRepository sheets;
    late MasteryRepository log;
    late CourseRepository courses;
    late StudyPlanner planner;
    late StudyPlanEntry plan;
    late String lecture, sheet;
    final now = DateTime.now();
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('day7');
      addTearDown(() => deleteTree(dir));
      final db = await AppDatabase.open(path: '${dir.path}/notes.db');
      final notes = NoteRepository(db);
      final settings = SettingsRepository(db);
      lecture = await notes.createNote(title: 'Lecture 3');
      sheet = await notes.createNote(title: 'Sheet 4');
      sheets = ProblemSheetRepository(LearningRepository(db));
      log = MasteryRepository(db);
      courses = CourseRepository(settings);
      planner = StudyPlanner(settings, CardRepository(db), TaskRepository(db),
          calendar: FakeStudyCalendar(), readNote: (id) async => NoteShape(noteId: id, title: 'Lecture 3', pdfPages: 10, pdfOutline: const [(title: 'Determinants', level: 1, page: 0)]));
      await planner.load();
      plan = planner.draft(name: 'Algebra', exam: DateTime(now.year, now.month, now.day + 20)).copyWith(units: await planner.unitsOf(lecture), cardSources: () => const {});
    });

    // 1. The sheet is read: two problems
    final split = splitSheet([
      lines(['Problem Set 4', 'Problem 1 (6 points)', 'Compute the determinant.', 'Problem 2 (4 points)', 'Show that it is linear.']),
    ]);
    expect(split.recognised, isTrue, reason: 'step 1: it looks like a problem sheet');
    expect([for (final c in split.cuts) c.label].join(', '), '1, 2');

    // 2. Each problem is set beside the lecture, worked on and checked
    PlanProgress progress(Iterable<MasteryEntry> entries) => PlanProgress.of(plan, now, index: MasteryIndex.of(const [], entries.toList()));
    expect(progress(const []).recallAtExam, isNull);
    expect(progress(const []).readiness, 0);
    await real(tester, () async {
      await sheets.mark(sheet, split, 1);
      var problems = (await sheets.of(sheet))!.problems;
      for (final p in problems) {
        await sheets.setPlaces(sheet, p, [Place(lecture, 0)]);
      }
      problems = (await sheets.of(sheet))!.problems;
      await sheets.record(sheet, problems[0], ProblemResult.right, log);
      await sheets.setState(problems[0], ProblemState.done);
      await sheets.setState(problems[1], ProblemState.stuck);
    }, 'step 2: the sheet is worked on');
    final after = progress(await real(tester, () => log.all(), 'step 2: the evidence is read'));
    expect(after.recallAtExam, isNotNull, reason: 'step 2: what was solved counts for the lecture part of the plan');
    expect(after.covered, inExclusiveRange(0, 0.5), reason: 'step 2: the solved problem covers its page, and only that, without a session');
    expect(after.readiness, inExclusiveRange(0, after.covered));
    final unsolved = await real(tester, () => unsolvedProblems(sheets), 'step 2: what is not solved');
    expect([for (final u in unsolved) u.problem.label].join(', '), '2');

    // 3. Handing in names what is still open
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: HandInDialog(
            title: 'Hand in Sheet 4',
            subtitle: 'Algebra',
            problems: [(id: 'a', label: '1', status: 'Done', open: false), (id: 'b', label: '2', status: 'Nothing written yet', open: true)],
            pages: [(title: 'Page 1, with the questions', pages: [0], chosen: true)],
            canMark: true,
            name: 'Sheet 4'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Nothing written yet'), findsOneWidget);
    await real(tester, () async {
      await courses.save(const Course(folderId: 'algebra'));
      await courses.markHandedIn('algebra', 'sheets');
      await courses.load();
    }, 'step 3: the graded part is marked as handed in');
    expect(courses.of('algebra')!.handedIn.join(), 'sheets');
  });
}
