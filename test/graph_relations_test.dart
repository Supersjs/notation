import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/graph_filter.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/screens/graph_relations.dart';

const _said = GraphEvidence(noteId: 'n1', page: 2, quote: 'words');

/// A heap (0) that requires a tree (1) and is part of nothing; an array (2) that contrasts with it, said from the array's side.
KnowledgeGraph _graph() => KnowledgeGraph(
      mode: 'concepts',
      builtAt: DateTime(2026),
      clusters: const [],
      nodes: [
        GraphNode(id: 'c:heap', kind: GraphNodeKind.concept, label: 'Heap', noteId: 'n1', page: 0),
        GraphNode(id: 'c:tree', kind: GraphNodeKind.concept, label: 'Tree'),
        GraphNode(id: 'c:array', kind: GraphNodeKind.concept, label: 'Array'),
      ],
      edges: const [
        GraphEdge(0, 1, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, evidence: [_said]), GraphRelation(ConceptRelation.partOf, reversed: true)]),
        GraphEdge(0, 2, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.contrastsWith, reversed: true)]),
      ],
    );

void main() {
  test('relations are grouped by type and worded from the side of the chosen concept', () {
    final g = _graph();
    // (as text: lists inside records are compared by identity)
    expect([for (final r in relationGroups(g, 0, g.edges)) '${r.heading}: ${r.ends.map((e) => g.nodes[e.other].label).join(', ')}'], ['Requires: Tree', 'Has parts: Tree', 'Contrasts with: Array']);
    expect([for (final r in relationGroups(g, 1, g.edges)) r.heading], ['Required by', 'Part of']);
    // (a relation without a direction reads the same from both ends)
    expect([for (final r in relationGroups(g, 2, g.edges)) r.heading], ['Contrasts with']);
  });

  test('a line says two of its relations and then how many more', () {
    const relations = [GraphRelation(ConceptRelation.requires), GraphRelation(ConceptRelation.requires, reversed: true), GraphRelation(ConceptRelation.isA), GraphRelation(ConceptRelation.causes)];
    expect(lineLabel(relations), 'requires, is a +1');
    expect(lineLabel(relations.sublist(0, 2)), 'requires');
  });

  test('hidden types of relation are not drawn, and a line that states nothing else goes', () {
    final g = _graph();
    const filter = GraphFilter(hiddenRelations: {ConceptRelation.contrastsWith, ConceptRelation.partOf});
    final f = filter.apply(g);
    expect(f.edges, hasLength(1));
    expect([for (final r in f.edges.single.relations) r.kind], [ConceptRelation.requires]);
    expect((filter.narrows, filter.count), (true, 1));
    expect(filter, isNot(const GraphFilter()));
    expect(filter, const GraphFilter(hiddenRelations: {ConceptRelation.partOf, ConceptRelation.contrastsWith}));
  });

  test('a concept rests on where it is and where its relations are stated', () {
    expect({for (final p in placesOfConcept(_graph(), 0)) (p.noteId, p.page)}, {('n1', 0), ('n1', 2)});
  });

  test('each kind of graph has its own name and icon', () {
    expect([for (final m in GraphMode.values) graphModeName(m.name)], ['Notes', 'Facts', 'Concepts']);
    expect({for (final m in GraphMode.values) graphModeIcon(m.name)}, hasLength(3));
  });
}
