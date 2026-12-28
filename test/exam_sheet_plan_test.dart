import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/data/settings_repository.dart';
import 'package:notes/data/task_repository.dart';
import 'package:notes/review/study_edits.dart';
import 'package:notes/review/study_material.dart';
import 'package:notes/review/study_planner.dart';
import 'package:notes/review/study_progress.dart';
import 'package:notes/review/study_schedule.dart';

import 'fake_study_calendar.dart';
import 'support/temp_dir.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  test('a time to make the exam sheet leaves the readiness of a plan as it was, planned or done, and logs no evidence', () async {
    final dir = await Directory.systemTemp.createTemp('sheet_plan');
    final db = await AppDatabase.open(path: '${dir.path}/a.db');
    final now = DateTime(2026, 6, 1, 8);
    final planner = StudyPlanner(SettingsRepository(db), CardRepository(db), TaskRepository(db),
        calendar: FakeStudyCalendar(),
        readNote: (id) async => NoteShape(noteId: id, title: 'Biology', pdfPages: 40, pdfOutline: const [(title: 'Cells', level: 1, page: 0)], documentText: ''),
        now: () => now);
    addTearDown(() async {
      planner.dispose();
      await db.close();
      await deleteTree(dir);
    });
    await planner.load();
    final draft = planner
        .draft(name: 'Biology', exam: DateTime(2026, 6, 12))
        .copyWith(units: await planner.unitsOf('n1'), cardSources: () => const {}, target: const CalendarTarget.calendar('srv/study'));
    final plan = await planner.approve(await planner.propose(draft));
    final before = PlanProgress.of(plan, now);

    final sheet = PlannedSession(DateTime(2026, 6, 10, 18), 45, const [SessionItem(WorkKind.note, minutes: 45, note: 'Make the exam sheet')]);
    final edit = UnitEdit.put('e1', now.millisecondsSinceEpoch, 'sheet-session', sheet, 'Biology');
    final changed = await planner.approve(await planner.propose(applyEdit(plan, edit)));
    final held = changed.sessions.where((s) => s.session.items.any((i) => i.note == 'Make the exam sheet')).toList();
    expect(held, hasLength(1));
    final after = PlanProgress.of(changed, now);
    expect(after.readiness, before.readiness);
    expect(after.covered, before.covered);

    await planner.begin(changed.id, held.single.key);
    await planner.finish(changed.id, held.single.key, const SessionReport(spent: 45, done: {0}));
    expect(PlanProgress.of(planner.plans.single, now).readiness, before.readiness);
    expect(await db.query('mastery_log'), isEmpty);
  });
}
