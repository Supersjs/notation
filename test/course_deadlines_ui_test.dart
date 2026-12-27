import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/app_services.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/data/task_repository.dart';
import 'package:notes/review/course.dart';
import 'package:notes/review/grades.dart';
import 'package:notes/screens/calendar_view.dart';
import 'package:notes/shortcuts/shortcut_service.dart';
import 'package:notes/style/app_theme.dart';
import 'package:notes/style/style_service.dart';
import 'package:notes/sync/caldav_service.dart';
import 'package:notes/sync/device_calendar_service.dart';
import 'support/temp_dir.dart';

/// The deadlines of the courses in the calendar, on a wide screen and on phones with large text.
void main() {
  setUpAll(AppDatabase.initFfi);

  late AppServices app;
  late CourseRepository courses;
  late String folder;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  Future<void> setUpData(WidgetTester tester, {bool task = false}) => tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('deadlines_');
        addTearDown(() => deleteTree(dir));
        final db = await AppDatabase.open(path: '${dir.path}/n.db');
        final repo = NoteRepository(db);
        final tasks = TaskRepository(db);
        courses = CourseRepository(repo.settings);
        folder = await repo.createFolder('Algebra');
        await courses.save(Course(folderId: folder, parts: [Assessment(id: 'final', name: 'Final', weight: 60, due: today)]));
        if (task) await tasks.createTask('Final', dueDate: today);
        app = AppServices(
          repository: repo,
          tasks: tasks,
          cards: CardRepository(db),
          courses: courses,
          caldav: CalDavService(repo.settings, tasks),
          device: DeviceCalendarService(repo.settings),
          style: StyleService.inMemory(),
          appTheme: AppTheme.inMemory(),
          shortcuts: ShortcutService.inMemory(mac: false),
        );
      });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('a graded part is in the calendar, can be hidden, and opens a sheet with its course', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await setUpData(tester);
    String? opened;
    await tester.pumpWidget(MaterialApp(home: CalendarView(repository: app.tasks, app: app, onOpenCourse: (id) => opened = id)));
    await settle(tester);
    // once in today's cell, once in the list of the day
    expect(find.text('Algebra · Final'), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('deadline-layer-toggle')));
    await settle(tester);
    expect(find.text('Algebra · Final'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('deadline-layer-toggle')));
    await settle(tester);

    await tester.tap(find.text('Algebra · Final').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('deadline-sheet')), findsOneWidget);
    expect(find.text('Counts 60 %'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('deadline-open-course')));
    await tester.pumpAndSettle();
    expect(opened, folder);

    // the calendar follows the courses
    await tester.runAsync(() => courses.save(Course(folderId: folder, parts: [Assessment(id: 'final', name: 'Final', due: today, grade: 90)])));
    await settle(tester);
    expect(find.text('Algebra · Final'), findsNothing);
  });

  testWidgets('a part that is a task of that day already is not shown twice', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await setUpData(tester, task: true);
    await tester.pumpWidget(MaterialApp(home: CalendarView(repository: app.tasks, app: app)));
    await settle(tester);
    expect(find.text('Algebra · Final'), findsNothing);
    expect(find.text('Final'), findsNWidgets(2), reason: 'the task itself');
  });

  for (final width in [400.0, 320.0]) {
    testWidgets('the sheet of a deadline fits ${width.round()} pixels with large text', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpData(tester);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)), child: child!),
        home: CalendarView(repository: app.tasks, app: app, onOpenCourse: (_) {}),
      ));
      await settle(tester);
      // (the month grid of a phone has dots; the day's list under it has the title)
      await tester.scrollUntilVisible(find.text('Algebra · Final'), 100, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Algebra · Final'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('deadline-open-course')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
