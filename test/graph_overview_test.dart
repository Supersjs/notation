import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/graph_filter.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/graph_overview.dart';

/// [sizes] nodes in each topic, all on the same spot, so that the bubbles have to be moved apart; [loose] nodes in none.
KnowledgeGraph _graph(List<int> sizes, {int loose = 0, List<GraphEdge> edges = const []}) => KnowledgeGraph(mode: 'facts', builtAt: DateTime(2026), edges: edges, clusters: [
      for (var c = 0; c < sizes.length; c++) GraphCluster(c, 'c$c', sizes[c]),
    ], nodes: [
      for (var c = 0; c < sizes.length; c++)
        for (var i = 0; i < sizes[c]; i++) GraphNode(id: '$c-$i', kind: GraphNodeKind.fact, label: '', cluster: c),
      for (var i = 0; i < loose; i++) GraphNode(id: 'loose$i', kind: GraphNodeKind.fact, label: '', x: 500),
    ]);

FilteredGraph _all(KnowledgeGraph g) => const GraphFilter().apply(g);

void main() {
  test('only a big graph with a few topics has an overview', () {
    final big = _graph([30, 20, 11]);
    expect(hasOverview(big, _all(big)), isTrue);
    final small = _graph([30, 20, 10]);
    expect(hasOverview(small, _all(small)), isFalse);
    final two = _graph([40, 40]);
    expect(hasOverview(two, _all(two)), isFalse);
  });

  test('a bubble for each topic, bigger with more members, none on another', () {
    final g = _graph([50, 20, 5, 5, 5], loose: 3);
    final o = buildOverview(g, _all(g), pixel: 2);
    expect(o.bubbles.map((b) => b.members.length), [50, 20, 5, 5, 5]);
    expect(o.loose, hasLength(3));
    expect(o.bubbles[0].radius, greaterThan(o.bubbles[1].radius));
    expect(o.bubbles[1].radius, greaterThan(o.bubbles[2].radius));
    for (var i = 0; i < o.bubbles.length; i++) {
      for (var j = i + 1; j < o.bubbles.length; j++) {
        final a = o.bubbles[i], b = o.bubbles[j];
        expect(math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2)), greaterThanOrEqualTo(a.radius + b.radius));
      }
      final b = o.bubbles[i];
      expect(o.left, lessThanOrEqualTo(b.x - b.radius));
      expect(o.right, greaterThanOrEqualTo(b.x + b.radius));
      expect(o.top, lessThanOrEqualTo(b.y - b.radius));
      expect(o.bottom, greaterThanOrEqualTo(b.y + b.radius));
    }
  });

  test('the lines between two topics are one, with their weights added', () {
    final g = _graph([2, 2, 2], edges: const [
      GraphEdge(0, 1, 1, GraphEdgeKind.similar), // inside a topic
      GraphEdge(0, 2, 0.5, GraphEdgeKind.similar),
      GraphEdge(1, 3, 0.25, GraphEdgeKind.link),
      GraphEdge(2, 4, 0.5, GraphEdgeKind.similar),
    ]);
    final o = buildOverview(g, _all(g), pixel: 1);
    expect([for (final l in o.links) (l.a, l.b, l.weight)], [(0, 1, 0.75), (1, 2, 0.5)]);
  });

  test('what the filter leaves out is not in it', () {
    final g = _graph([4, 4, 4]);
    final o = buildOverview(g, FilteredGraph({0, 1, 4}, const []), pixel: 1);
    expect({for (final b in o.bubbles) b.topic: b.members}, {0: [0, 1], 1: [4]});
  });
}
