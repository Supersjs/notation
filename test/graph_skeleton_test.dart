import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/graph_skeleton.dart';

void main() {
  GraphNode node(int i, [GraphNodeKind kind = GraphNodeKind.fact]) => GraphNode(id: 'n$i', kind: kind, label: 'n$i');

  group('skeletonOf', () {
    test('keeps a forest and the two strongest of each node, and drops the rest', () {
      // everything joined to everything: 0-1 the strongest, then 0-2, 0-3, 1-2, 1-3, 2-3
      const edges = [
        GraphEdge(0, 1, 0.9, GraphEdgeKind.similar),
        GraphEdge(0, 2, 0.8, GraphEdgeKind.similar),
        GraphEdge(0, 3, 0.7, GraphEdgeKind.similar),
        GraphEdge(1, 2, 0.6, GraphEdgeKind.similar),
        GraphEdge(1, 3, 0.5, GraphEdgeKind.similar),
        GraphEdge(2, 3, 0.4, GraphEdgeKind.similar),
      ];
      // (0-3 joins 3 to the rest; 1-2 is the second of 2; 1-3 the second of 3; 2-3 is the third of both)
      expect([for (final e in skeletonOf(4, edges)) (e.a, e.b)], [(0, 1), (0, 2), (0, 3), (1, 2), (1, 3)]);
    });

    test('a weak line that alone holds two parts together stays', () {
      final edges = [
        for (final (a, b) in [(0, 1), (0, 2), (1, 2), (3, 4), (3, 5), (4, 5)]) GraphEdge(a, b, 0.9, GraphEdgeKind.similar),
        const GraphEdge(2, 3, 0.1, GraphEdgeKind.similar),
      ];
      expect(skeletonOf(6, edges).any((e) => e.a == 2 && e.b == 3), isTrue);
    });

    test('lines that were written down are always drawn', () {
      final edges = [
        for (final kind in GraphEdgeKind.values)
          if (kind != GraphEdgeKind.similar)
            for (var i = 1; i < 6; i++) GraphEdge(0, i, 0.1, kind),
      ];
      expect(skeletonOf(6, edges), edges);
    });
  });

  group('neighbourhood', () {
    // 0 - 1 - 2 - 3, and a topic hub 4 that holds 1, 5 and 6
    final g = KnowledgeGraph(mode: 'facts', builtAt: DateTime(2026), clusters: const [], nodes: [
      for (var i = 0; i < 4; i++) node(i),
      node(4, GraphNodeKind.topic),
      node(5),
      node(6),
    ], edges: const [
      GraphEdge(0, 1, 1, GraphEdgeKind.similar),
      GraphEdge(1, 2, 1, GraphEdgeKind.similar),
      GraphEdge(2, 3, 1, GraphEdgeKind.similar),
      GraphEdge(4, 1, 1, GraphEdgeKind.member),
      GraphEdge(4, 5, 1, GraphEdgeKind.member),
      GraphEdge(4, 6, 1, GraphEdgeKind.member),
    ]);

    test('one step is the node and what is joined to it', () {
      expect(neighbourhood(g, g.edges, 1, 1), {0, 1, 2, 4});
    });

    test('the second step does not go through a hub', () {
      expect(neighbourhood(g, g.edges, 1, 2), {0, 1, 2, 3, 4});
      expect(neighbourhood(g, g.edges, 0, 2), {0, 1, 2, 4});
    });

    test('a hub that is chosen shows its members', () {
      expect(neighbourhood(g, g.edges, 4, 1), {4, 1, 5, 6});
    });
  });
}
