import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/screens/oral_exam_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/temp_dir.dart';

void main() {
  setUpAll(AppDatabase.initFfi);

  testWidgets('an exam without a model, on a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('oral_screen_');
    addTearDown(() => deleteTreeSync(dir));
    late Database db;
    late NoteRepository repository;
    await tester.runAsync(() async {
      db = await AppDatabase.open(path: '${dir.path}/notes.db');
      repository = NoteRepository(db);
      await repository.createNote(title: 'Linear algebra: rank of a matrix', id: 'n1');
    });
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)), child: child!),
      home: OralExamScreen(host: OralExamHost(repository: repository), notes: const [(id: 'n1', title: 'Linear algebra: rank of a matrix')]),
    ));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('oral-minutes-5')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('oral-minutes-5')));
    await tester.pump();
    await tester.scrollUntilVisible(find.byKey(const ValueKey('oral-start')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('oral-start')));
    for (var i = 0; i < 50 && find.byKey(const ValueKey('oral-problem')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    // (an empty note gives nothing to ask)
    expect(find.byKey(const ValueKey('oral-problem')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });
}
