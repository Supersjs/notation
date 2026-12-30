import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/app_database.dart';
import 'package:notes/data/note_repository.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/graph_service.dart';
import 'package:notes/screens/graph_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fact_writer_fake.dart';

List<GraphEvidence> _said(String words, [int times = 1]) => [for (var k = 0; k < times; k++) GraphEvidence(noteId: 'n1', page: k, quote: k == 0 ? words : '$words ($k)')];

/// A heap requires a binary tree and an array; a tree requires a node, and (on less evidence) a node a tree.
KnowledgeGraph _graph() {
  GraphNode node(String id, String label, double x, {List<GraphPlace> places = const [], String tag = 'concept'}) =>
      GraphNode(id: 'c:$id', kind: GraphNodeKind.concept, label: label, detail: 'What $label is.', noteId: 'n1', page: 0, tag: tag, x: x, y: x % 300, places: places);
  return KnowledgeGraph(
    mode: 'concepts',
    builtAt: DateTime(2026),
    clusters: const [],
    nodes: [
      node('heap', 'Heap', 0, tag: 'method', places: const [GraphPlace(noteId: 'n1', page: 0, quote: 'A heap (HP) is kept.', name: 'Heap (HP)')]),
      node('tree', 'Binary tree', 200),
      node('array', 'Array', 400),
      node('node', 'Node', 600),
    ],
    edges: [
      GraphEdge(0, 1, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, evidence: _said('A heap is a binary tree.'))]),
      GraphEdge(0, 2, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, evidence: _said('A heap lies in an array.'))]),
      GraphEdge(1, 3, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, evidence: _said('A tree is made of nodes.', 2)), GraphRelation(ConceptRelation.requires, reversed: true, evidence: _said('A node hangs in a tree.'))]),
      GraphEdge(2, 3, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.contrastsWith, evidence: _said('An array is not nodes.'))]),
    ],
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<List<(String, int?)>> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1500, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late GraphService service;
  await tester.runAsync(() async {
    final db = await AppDatabase.open(path: inMemoryDatabasePath);
    await db.delete('saved_graphs');
    final repo = NoteRepository(db);
    service = GraphService(repo, enabled: () => false);
    await repo.knowledge.saveGraph(name: 'g', mode: 'concepts', folderId: null, payload: _graph().encode());
  });
  final opened = <(String, int?)>[];
  await tester.pumpWidget(MaterialApp(home: GraphView(service: service, onOpen: (id, page) => opened.add((id, page)))));
  await _settle(tester);
  return opened;
}

Future<void> _choose(WidgetTester tester, String name) async {
  await tester.enterText(find.byKey(const ValueKey('graph-search')), name);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await _settle(tester);
}

void main() {
  setUpAll(AppDatabase.initFfi);

  testWidgets('the panel of a concept says its kind, its other names and its relations with their words', (tester) async {
    final opened = await _open(tester);
    await _choose(tester, 'Heap');
    expect(find.text('Method'), findsOneWidget);
    expect(find.text('Also called: HP'), findsOneWidget);
    expect(find.text('Requires'), findsOneWidget);
    expect(find.text('"A heap is a binary tree."'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('graph-evidence-c:heap-requires-from-c:tree-0')));
    await _settle(tester);
    expect(opened, [('n1', 0)]);
    // the other concept is a way to it, and reads the same relation from its own side
    await tester.tap(find.byKey(const ValueKey('graph-end-c:heap-requires-from-c:tree')));
    await _settle(tester);
    expect(find.text('Required by'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what is needed first is listed in order, says the circle it cut, and a wrong link can be taken out', (tester) async {
    await _open(tester);
    await _choose(tester, 'Heap');
    await tester.tap(find.byKey(const ValueKey('graph-needs')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('graph-needs-list')), findsOneWidget);
    double top(String id) => tester.getTopLeft(find.byKey(ValueKey('graph-needs-step-c:$id'))).dy;
    expect(top('array'), lessThan(top('node')));
    expect(top('node'), lessThan(top('tree')));
    expect(top('tree'), lessThan(top('heap')));
    expect(find.textContaining('AI model read these links'), findsOneWidget);
    expect(find.byKey(const ValueKey('graph-needs-cuts')), findsOneWidget);
    expect(find.text('"A node hangs in a tree."'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('graph-needs-remove-needs-c:heap-c:array')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('graph-needs-step-c:array')), findsNothing);
    expect(find.byKey(const ValueKey('graph-needs-step-c:tree')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('graph-needs-close')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('graph-details')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('taking out a link with more than one relation on it says that all of them went', (tester) async {
    await _open(tester);
    await _choose(tester, 'Heap');
    await tester.tap(find.byKey(const ValueKey('graph-needs')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('graph-needs-remove-needs-c:tree-c:node')));
    await _settle(tester);
    expect(find.text('Link removed, with all 2 relations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a type of relation can be left out', (tester) async {
    await _open(tester);
    await _choose(tester, 'Array');
    expect(find.text('Contrasts with'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('graph-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('graph-filter-relation-contrastsWith')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Contrasts with'), findsNothing);
    expect(find.text('Required by'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a screen reader hears the name, the kind and the number of relations of a concept', (tester) async {
    final handle = tester.ensureSemantics();
    await _open(tester);
    expect(find.bySemanticsLabel('Heap, Method, 2 relations'), findsOneWidget);
    expect(find.bySemanticsLabel('Binary tree, Concept, 3 relations'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets('a graph of concepts can be chosen, and says that the text of the notes goes to a model', (tester) async {
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late GraphService service;
    await tester.runAsync(() async {
      final db = await AppDatabase.open(path: inMemoryDatabasePath);
      await db.delete('saved_graphs');
      service = GraphService(NoteRepository(db), ai: factWriterService());
    });
    await tester.pumpWidget(MaterialApp(home: GraphView(service: service, onOpen: (id, page) {})));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('graph-generate')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('graph-create-concepts')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('graph-mode-concepts')));
    await tester.pumpAndSettle();
    expect(find.textContaining('The text of your notes is sent to it'), findsOneWidget);
    expect(find.text('Concepts are found by: Fact writer'), findsOneWidget);
    expect(find.byKey(const ValueKey('graph-note-hubs')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
