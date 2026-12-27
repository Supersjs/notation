import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/ai/note_agent.dart' show ChatMade;
import 'package:notes/ai/study_makers.dart';
import 'package:notes/ai/text_provider.dart';
import 'package:notes/jobs/job.dart';
import 'package:notes/jobs/job_runner.dart';
import 'package:notes/screens/job_card.dart';

/// Makes a record only. A call waits for [gate], fails for the kinds in [failing]; what is [used] is left by undo.
class _Makers implements StudyMakers {
  Completer<void>? gate;
  final failing = <MakerKind>{};
  final used = <MadeKind>{};
  final locked = <String>{};

  @override
  Future<Made> make(MakerCall call, {AiCancel? cancel, void Function(String progress)? onProgress}) async {
    onProgress?.call('Reading Lecture 4');
    await gate?.future;
    if (cancel?.cancelled ?? false) throw StateError('stopped');
    if (failing.contains(call.kind)) throw StateError('The AI service did not answer');
    final kind = switch (call.kind) {
      MakerKind.quiz => MadeKind.quiz,
      MakerKind.exam => MadeKind.exam,
      MakerKind.cards => MadeKind.cards,
      MakerKind.summary || MakerKind.guide => MadeKind.text,
      MakerKind.weak => MadeKind.weak,
      MakerKind.sessions => MadeKind.sessions,
    };
    return Made(kind: kind, id: kind.name, title: 'Secret biology', count: 4, noteIds: call.noteIds, madeIds: const ['x']);
  }

  @override
  Future<bool> undo(Made made) async => !used.contains(made.kind);

  @override
  Future<Set<String>> readable(Set<String> noteIds) async => noteIds.difference(locked);
}

StudyJob _job([String id = 'j', List<MakerKind> kinds = const [MakerKind.weak, MakerKind.guide, MakerKind.quiz, MakerKind.sessions]]) => StudyJob(
      id: id,
      title: 'Secret biology',
      kind: JobKind.exam,
      startedAt: DateTime(2027),
      steps: [for (final k in kinds) JobStep(MakerCall(kind: k, noteIds: const {'a'}), label: makerName(k))],
    );

void main() {
  late _Makers makers;
  late JobRunner runner;
  final opened = <(MadeKind, int)>[];

  setUp(() {
    makers = _Makers();
    opened.clear();
  });

  /// Made in the test itself, not in [setUp]: the futures of a runner made outside the clock of a widget test never come through in it.
  void begin() {
    runner = JobRunner(makers: makers);
    addTearDown(runner.dispose);
  }

  Future<void> show(WidgetTester tester, String id, {bool narrow = true}) async {
    tester.view.physicalSize = Size(narrow ? 320 : 900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(narrow ? 2 : 1)), child: child!),
      home: Scaffold(body: SingleChildScrollView(child: JobCard(runner: runner, jobId: id, onOpen: (made, i) => opened.add((made.kind, i)), names: (ids) async => ['Lecture 4']))),
    ));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('running, then finished: states, words for a screen reader, one action for each step', (tester) async {
    begin();
    final semantics = tester.ensureSemantics();
    makers.gate = Completer<void>();
    await runner.start(_job());
    await show(tester, 'j');
    expect(tester.takeException(), isNull);
    expect(find.text('0 of 4 done'), findsOneWidget);
    expect(find.text('Reading Lecture 4'), findsOneWidget);
    expect(find.text('This goes on when you leave the note.'), findsOneWidget);
    expect(find.byKey(const ValueKey('job-stop')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Running')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Waiting')), findsWidgets);
    expect(JobCard.onScreen('j'), isTrue);

    makers.gate!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('3 things made. The study sessions wait for you.'), findsOneWidget);
    expect(find.text('Lecture 4'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('job-look-3')));
    expect(opened, [(MadeKind.sessions, 3)]);
    expect(find.byKey(const ValueKey('job-undo')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a queued job says it waits; a failed step can be tried again; undo all says what stayed', (tester) async {
    begin();
    makers.gate = Completer<void>();
    makers.failing.add(MakerKind.guide);
    await runner.start(_job('first'));
    await runner.start(_job('second'));
    await show(tester, 'second');
    expect(find.textContaining('Waits for another job to finish.'), findsOneWidget);
    makers.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('The AI service did not answer'), findsOneWidget);
    makers.failing.clear();
    await tester.ensureVisible(find.byKey(const ValueKey('job-retry-1')));
    await tester.tap(find.byKey(const ValueKey('job-retry-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-retry-1')), findsNothing);

    makers.used.add(MadeKind.quiz);
    await tester.ensureVisible(find.byKey(const ValueKey('job-undo')));
    await tester.tap(find.byKey(const ValueKey('job-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-left')), findsOneWidget);
    expect(find.textContaining('It was changed or used since'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stopped: Go on, Undo all, Remove, and nothing is sent until then', (tester) async {
    begin();
    makers.gate = Completer<void>();
    await runner.start(_job());
    await show(tester, 'j');
    await runner.stop('j');
    makers.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Stopped.'), findsOneWidget);
    expect(find.text('Nothing is sent to your AI service until you tap Go on.'), findsOneWidget);
    expect(find.byKey(const ValueKey('job-remove')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('job-go-on')));
    await tester.tap(find.byKey(const ValueKey('job-go-on')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-go-on')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a locked note takes its words from the checklist; a job that is gone is one line', (tester) async {
    begin();
    await runner.start(_job());
    await show(tester, 'j', narrow: false);
    await tester.pumpAndSettle();
    expect(find.text('Secret biology'), findsOneWidget);
    makers.locked.add('a');
    await runner.check();
    await tester.pumpAndSettle();
    expect(find.textContaining('Secret'), findsNothing);
    await runner.dismiss('j');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-gone')), findsOneWidget);
  });

  testWidgets('a single thing an answer made can be opened and taken back', (tester) async {
    final made = ChatMade(const Made(kind: MadeKind.quiz, id: 'q', title: 'Cells', count: 8, noteIds: {'a'}, madeIds: ['r@1']));
    final undone = <ChatMade>[];
    final asked = <ChatMade>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MadeRows(made: [made], onOpen: asked.add, onUndo: undone.add))));
    expect(find.text('8 questions'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('made-open-0')));
    await tester.tap(find.byKey(const ValueKey('made-undo-0')));
    expect(asked, [made]);
    expect(undone, [made]);
  });

  testWidgets('proposed sessions that were approved are not offered again, also after the conversation was kept', (tester) async {
    final made = ChatMade(const Made(kind: MadeKind.sessions, title: 'Biology', count: 4, noteIds: {'a'}, madeIds: ['day:2027-01-10']));
    Future<void> rows(ChatMade m) => tester.pumpWidget(MaterialApp(home: Scaffold(body: MadeRows(made: [m], onOpen: (_) {}, onUndo: (_) {}))));
    await rows(made);
    expect(find.byKey(const ValueKey('made-open-0')), findsOneWidget);
    made.approved = true;
    await rows(ChatMade.fromJson(made.toJson())!);
    expect(find.text('Study sessions approved'), findsOneWidget);
    expect(find.text('Not in your calendar yet'), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });

  test('undo all leaves approved sessions and says so', () async {
    begin();
    await runner.start(_job('j', const [MakerKind.quiz, MakerKind.sessions]));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await runner.approved('j', 1);
    final undone = await runner.undo('j');
    expect(undone.undone, 1);
    expect(undone.left.single.why, 'You approved them, so they stay in your study plan.');
    expect(runner.job('j')!.steps.last.state, JobStepState.done);
  });
}
