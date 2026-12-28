import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/pdf/question_split.dart';
import 'package:notes/screens/hand_in_dialog.dart';
import 'package:notes/screens/problem_strip.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Widget app(Widget child) => MaterialApp(
        builder: (context, c) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)), child: c!),
        home: Scaffold(body: Column(children: [child])),
      );

  Future<void> narrow(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  for (final width in [320.0, 400.0]) {
    testWidgets('the strip of a sheet fits at $width with large text', (tester) async {
      await narrow(tester, width);
      late Directory dir;
      late Database db;
      late SheetController controller;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('strip');
        db = await AppDatabase.open(path: '${dir.path}/a.db');
        final now = DateTime.now().millisecondsSinceEpoch;
        await db.insert('notes', {'id': 'sheet', 'title': 'Sheet 4', 'created_at': now, 'updated_at': now});
        controller = SheetController(
            notes: NoteRepository(db), noteId: 'sheet', readLines: () async => const []);
        await controller.repository.mark('sheet', const SheetSplit([SheetCut(page: 0, y: 0.1, label: '1'), SheetCut(page: 0, y: 0.5, label: '2'), SheetCut(page: 1, y: 0.1, label: '3')], recognised: true), 2);
        await controller.load();
      });
      addTearDown(() async {
        controller.dispose();
        await tester.runAsync(() async {
          await db.close();
          await dir.delete(recursive: true);
        });
      });
      await tester.pumpWidget(app(ProblemStrip(
          controller: controller, pages: () => 2, onGo: (_) {}, onShowQuestion: (_) {}, onOwnPage: (_) {}, onMorePage: (_) {}, onMark: (_, _) {}, onBorders: () {}, onHandIn: () {})));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('1'), findsWidgets);
    });

    testWidgets('handing in fits at $width with large text and names what is open', (tester) async {
      await narrow(tester, width);
      await tester.pumpWidget(app(const Expanded(
          child: HandInDialog(
              title: 'Hand in Sheet 4',
              subtitle: 'Linear algebra',
              problems: [(id: 'a', label: '1', status: 'Done', open: false), (id: 'b', label: '2', status: 'Nothing written yet', open: true)],
              pages: [(title: 'Page 1, with the questions', pages: [0], chosen: true)],
              canMark: true,
              name: 'Sheet 4'))));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Nothing written yet'), findsOneWidget);
    });
  }
}
