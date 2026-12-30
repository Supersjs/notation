import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/graph/graph_changes.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/graph_service.dart';
import 'package:notes/screens/graph_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A graph service that answers what changed with what the test says, and remembers what was asked of it.
class _Answering extends GraphService {
  _Answering(super.notes);

  Future<GraphChanges?> Function(int id) answer = (_) async => null;
  final asked = <int>[], updated = <int>[];
  bool ready = true;

  @override
  Future<GraphChanges?> changesOf(int id) {
    asked.add(id);
    return answer(id);
  }

  @override
  Future<void> update(int id) async => updated.add(id);

  @override
  bool get canWrite => ready;

  @override
  String get writerName => 'Fact writer';

  void ping() => notifyListeners();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The view over one kept graph of the mode [mode] for each of [names]; the last one is in front.
Future<(_Answering, List<int>)> _open(WidgetTester tester, GraphChanges? changes, {String mode = 'facts', List<String> names = const ['g'], bool ready = true, Future<GraphChanges?> Function(int id)? answer, Size size = const Size(1500, 900)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late _Answering service;
  final ids = <int>[];
  await tester.runAsync(() async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    await db.delete('saved_graphs');
    final repo = NoteRepository(db);
    service = _Answering(repo)
      ..ready = ready
      ..answer = answer ?? (_) async => changes;
    final graph = KnowledgeGraph(mode: mode, builtAt: DateTime(2026), clusters: const [], edges: const [], nodes: [GraphNode(id: 'n', kind: GraphMode.of(mode).nodeKind, label: 'one')]);
    for (final name in names) {
      ids.add(await repo.knowledge.saveGraph(name: name, mode: mode, folderId: null, payload: graph.encode()));
    }
  });
  await tester.pumpWidget(MaterialApp(home: GraphView(service: service, onOpen: (id, page) {})));
  await _settle(tester);
  return (service, ids);
}

final _line = find.byKey(const ValueKey('graph-update-line')), _button = find.byKey(const ValueKey('graph-update')), _dialog = find.byKey(const ValueKey('graph-update-dialog'));

Finder _inDialog(String text) => find.descendant(of: _dialog, matching: find.text(text));

void main() {
  setUpAll(AppDatabase.initFfi);

  for (final (what, changes) in const [('up to date', GraphChanges()), ('made by hand', GraphChanges(byHand: true))]) {
    testWidgets('nothing shows for a graph that is $what', (tester) async {
      await _open(tester, changes);
      expect(_line, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('changed notes are counted, and on a phone the line fits', (tester) async {
    await _open(tester, const GraphChanges(added: 2, changed: 2, removed: 1, requests: 3), size: const Size(360, 740));
    expect(find.text('5 notes changed'), findsOneWidget);
    expect(_button, findsOneWidget);
    expect(_dialog, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a run that sends requests says how many, to whom and what, and waits for a yes', (tester) async {
    final (service, ids) = await _open(tester, const GraphChanges(changed: 1, requests: 3));
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(_inDialog('About 3 requests to the AI model.'), findsOneWidget);
    expect(_inDialog('Facts are written by: Fact writer'), findsOneWidget);
    expect(_inDialog('The text of the changed notes is sent to it (locked notes are left out).'), findsOneWidget);
    expect(service.updated, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.updated, isEmpty);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('graph-update-go')));
    await _settle(tester);
    expect(service.updated, ids);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a run that sends nothing just starts', (tester) async {
    final (service, ids) = await _open(tester, const GraphChanges(changed: 1), mode: 'notes');
    expect(find.text('1 note changed'), findsOneWidget);
    await tester.tap(_button);
    await _settle(tester);
    expect(_dialog, findsNothing);
    expect(service.updated, ids);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('when it is not known what changed, no number is said and it still asks before sending', (tester) async {
    final (service, _) = await _open(tester, const GraphChanges(unknown: true), mode: 'concepts');
    expect(find.textContaining('not known what changed'), findsOneWidget);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.textContaining('About'), findsNothing);
    expect(_inDialog('The text of notes not read before is sent to it (locked notes are left out).'), findsOneWidget);
    expect(service.updated, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without the model that is needed there is its message and no button', (tester) async {
    await _open(tester, const GraphChanges(changed: 2, requests: 2), ready: false);
    expect(find.byKey(const ValueKey('graph-update-model')), findsOneWidget);
    expect(_button, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('notifications of the service do not ask again, coming back to the app does, and a line put away stays away until the answer is another', (tester) async {
    var changes = const GraphChanges(changed: 1);
    final (service, ids) = await _open(tester, null, answer: (_) async => changes);
    expect(service.asked, ids);
    for (var i = 0; i < 20; i++) {
      service.ping();
    }
    await _settle(tester);
    expect(service.asked, ids);

    await tester.tap(find.byKey(const ValueKey('graph-update-later')));
    await _settle(tester);
    expect(_line, findsNothing);

    Future<void> comeBack() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(tester);
    }

    await comeBack();
    expect(service.asked, [ids.single, ids.single]);
    expect(_line, findsNothing);
    changes = const GraphChanges(changed: 2);
    await comeBack();
    expect(find.text('2 notes changed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an answer that comes for a graph that is no longer in front is dropped', (tester) async {
    final answers = <int, Completer<GraphChanges?>>{};
    final (service, ids) = await _open(tester, null, names: const ['first', 'second'], answer: (id) => (answers[id] ??= Completer<GraphChanges?>()).future);
    expect(service.asked, [ids.last]);
    service.selectedId = ids.first;
    service.ping();
    await _settle(tester);
    expect(service.asked, [ids.last, ids.first]);
    answers[ids.last]!.complete(const GraphChanges(changed: 7));
    await _settle(tester);
    expect(_line, findsNothing);
    answers[ids.first]!.complete(const GraphChanges(changed: 2));
    await _settle(tester);
    expect(find.text('2 notes changed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
