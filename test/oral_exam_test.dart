import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/card_repository.dart';
import 'package:notes/data/learning_repository.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/review/ai_role.dart';
import 'package:notes/review/mastery.dart';
import 'package:notes/review/mastery_repository.dart';
import 'package:notes/review/mastery_service.dart';
import 'package:notes/pdf/question_split.dart';
import 'package:notes/review/oral_exam.dart';
import 'package:notes/review/problem_sheet.dart';
import 'package:notes/review/routine.dart';
import 'package:notes/review/study_material.dart';

import 'support/temp_dir.dart';

const _place = OralPlace(noteId: 'n1', noteTitle: 'Algebra', page: 0, text: '# Rank\n\nRank: the number of independent columns of a matrix.');

OralExam _exam(List<(String, double)> rows, {bool model = false, AiRole role = AiRole.youFirst, String reply = ''}) => OralExam(
      pickQuestions(const [_place], const [], MasteryIndex.empty, DateTime.now(), 3),
      minutes: 10,
      model: model ? (p, {maxTokens = 900, cancel}) async => reply : null,
      log: (item, score) async => rows.add((item.question.prompt, score)),
      roleOf: (_) => role,
    );

void main() {
  setUpAll(AppDatabase.initFfi);

  test('a problem sheet is not asked about as lecture text', () async {
    final dir = await Directory.systemTemp.createTemp('oral_sheet');
    final db = await AppDatabase.open(path: '${dir.path}/a.db');
    addTearDown(() async {
      await db.close();
      await deleteTree(dir);
    });
    final notes = NoteRepository(db);
    final id = await notes.createNote(title: 'Sheet 4');
    final note = (await notes.loadNote(id))!..documentText = _place.text;
    await notes.saveNote(note);
    expect((await oralPlaces(notes, [id], const {})).map((p) => p.text).join(), contains('Rank'));
    await ProblemSheetRepository(LearningRepository(db)).mark(id, const SheetSplit([SheetCut(page: 0, y: 0.1, label: '1')], recognised: true), 1);
    expect((await oralPlaces(notes, [id], const {})).map((p) => p.text).join(), isEmpty);
  });

  test('definitions and headings give questions, the weakest place first', () {
    const strong = OralPlace(noteId: 'n2', noteTitle: 'Old', page: 0, text: 'Basis: a set that spans and is independent.');
    final found = candidatesOf(_place, const []);
    expect(found.map((q) => q.from).toList(), [OralFrom.definition, OralFrom.heading]);
    final picked = pickQuestions(const [strong, _place], const [], MasteryIndex.empty, DateTime.now(), 2);
    expect(picked.map((q) => q.place.noteId).toList(), ['n2', 'n1']);
  });

  test('the replies of a model are read, a reply without points is none', () {
    final mark = parseOralMark('SAID: columns\nhalf: independence\n**MISSING**: rows\nFOLLOWUP: And the rows?');
    expect(mark!.points.map((p) => p.state).toList(), [PointState.said, PointState.half, PointState.missing]);
    expect(mark.followUp, 'And the rows?');
    expect(parseOralMark('I think it is fine.'), isNull);
    expect(parseOralQuestion('QUESTION: What is rank?\nANSWER: The number.')?.question, 'What is rank?');
  });

  test('one row for an answered question, none for a skipped one', () async {
    final rows = <(String, double)>[];
    final exam = _exam(rows);
    await exam.prepare();
    await exam.answer('');
    exam.markOwn(PointState.said);
    await exam.next();
    await exam.next(); // (skipped)
    expect(rows.map((r) => r.$2).toList(), [1.0]);
    exam.dispose();
  });

  test('a follow-up belongs to its question, and there are at most two', () async {
    final rows = <(String, double)>[];
    final exam = _exam(rows, model: true, reply: 'SAID: a\nMISSING: b\nFOLLOWUP: and b?');
    await exam.prepare();
    await exam.answer('one');
    await exam.answer('two');
    await exam.answer('three');
    expect(exam.current.followUps.length, maxFollowUps);
    await exam.end();
    expect(rows.map((r) => r.$2).toList(), [0.5]);
    exam.dispose();
  });

  test('an example shown first counts as help, and as nothing when no answer follows', () async {
    final rows = <(String, double)>[];
    final exam = _exam(rows, role: AiRole.draftFirst);
    await exam.prepare();
    await exam.showExample();
    await exam.answer('mine');
    exam.markOwn(PointState.said);
    await exam.next();
    await exam.showExample();
    await exam.end();
    expect(rows.map((r) => r.$2).toList(), [0.5, 0.0]);
    final first = _exam(rows);
    expect(first.offersExample, false);
    exam.dispose();
    first.dispose();
  });

  test('a note locked while the exam runs: its question is passed, logged nowhere and left out', () async {
    var open = true;
    final rows = <String>[];
    var asked = 0;
    final exam = OralExam(
      pickQuestions(const [_place], const [], MasteryIndex.empty, DateTime.now(), 2),
      minutes: 10,
      model: (p, {maxTokens = 900, cancel}) async {
        asked++;
        return 'MISSING: b';
      },
      log: (item, score) async => rows.add(item.question.prompt),
      roleOf: (_) => AiRole.draftFirst,
      readable: (_) async => open,
    );
    await exam.prepare();
    open = false;
    await exam.answer('mine');
    expect(exam.current.locked, true);
    expect(exam.current.answers, isEmpty);
    expect(asked, 0);
    await exam.next();
    expect(exam.current.locked, true);
    await exam.showExample();
    expect(exam.current.exampleShown, false);
    await exam.next();
    expect(exam.over, true);
    expect(rows, isEmpty);
    expect(exam.gone, isEmpty);
    expect(exam.leftOut, 2);
    expect(missedCards(exam.gone), isEmpty);
    exam.dispose();
  });

  test('a note locked after an answer was marked keeps its words out of the summary and the cards', () async {
    var open = true;
    final rows = <String>[];
    final exam = OralExam(
      pickQuestions(const [_place], const [], MasteryIndex.empty, DateTime.now(), 1),
      minutes: 10,
      model: (p, {maxTokens = 900, cancel}) async => 'MISSING: b',
      log: (item, score) async => rows.add(item.question.prompt),
      readable: (_) async => open,
    );
    await exam.prepare();
    await exam.answer('mine');
    open = false;
    await exam.end();
    expect(rows, isEmpty);
    expect(exam.gone, isEmpty);
    expect(exam.leftOut, 1);
    expect(missedCards(exam.gone), isEmpty);
    exam.dispose();
  });

  test('a routine with an oral exam is kept, and a step of an unknown kind is left out', () {
    final r = Routine.fromData('routine:mine', {
      'steps': [
        {'k': 'oral', 'min': 15},
        {'k': 'from-a-later-version'},
      ],
    });
    expect(r.steps.map((s) => s.kind).toList(), [StepKind.oral]);
    expect(r.steps.single.minutes, 15);
  });

  test('what an oral exam showed changes the recall of the part it asked about', () async {
    final dir = Directory.systemTemp.createTempSync('oral_exam_');
    addTearDown(() => deleteTreeSync(dir));
    final db = await AppDatabase.open(path: '${dir.path}/notes.db');
    final log = MasteryRepository(db);
    final service = MasteryService(cards: CardRepository(db), log: log);
    addTearDown(service.dispose);
    const unit = StudyUnit(id: 'u', noteId: 'n1', title: 'Rank', fromPage: 0, toPage: 0, minutes: 5);
    final now = DateTime.now();
    await service.refresh();
    expect(service.index.forUnit(unit, now).recall, isNull);

    final exam = OralExam(
      pickQuestions(const [_place], const [], service.index, now, 1),
      minutes: 5,
      log: (item, score) => log.add(MasteryEntry.now(item.question.place.noteId, score, page: item.question.place.page, kind: MasteryEntry.quiz, ref: 'oral')),
    );
    await exam.prepare();
    await exam.answer('');
    exam.markOwn(PointState.missing);
    await exam.end();
    await service.refresh();
    expect(service.index.forUnit(unit, DateTime.now()).recall, isNotNull);
    expect((await log.all()).single.kind, MasteryEntry.quiz);
    exam.dispose();
    await db.close();
  });
}
