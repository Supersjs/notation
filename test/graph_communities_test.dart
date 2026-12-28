import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/data/locked_graphs.dart';
import 'package:notes/graph/communities.dart';
import 'package:notes/graph/graph_builder.dart';
import 'package:notes/graph/graph_model.dart';

/// Every pair of the nodes [from] to `from + size - 1`, with weight 1.
List<(int, int, double)> _clique(int from, int size) => [
      for (var a = from; a < from + size; a++)
        for (var b = a + 1; b < from + size; b++) (a, b, 1.0),
    ];

/// [count] cliques of [size], each joined to the next by one edge, the last to the first.
List<(int, int, double)> _ring(int count, int size) => [
      for (var c = 0; c < count; c++) ...[
        ..._clique(c * size, size),
        (c * size + size - 1, ((c + 1) % count) * size, 1.0),
      ],
    ];

/// A graph of facts with the titles [labels], joined as [edges] say (as links a person made: no vectors are needed).
KnowledgeGraph _graph(List<String> labels, List<(int, int, double)> edges, {int minTopicSize = 2, String detail = ''}) => buildGraph(
      'facts',
      [for (var i = 0; i < labels.length; i++) GraphInput(id: 'n$i', kind: GraphNodeKind.fact, label: labels[i], detail: detail, noteId: 'note$i')],
      links: [for (final (a, b, _) in edges) ('n$a', 'n$b')],
      settings: GraphSettings(minTopicSize: minTopicSize, topicHubs: false),
    );

/// Whether the nodes of every community can be reached from one another without leaving it.
bool _allConnected(List<int> community, List<(int, int, double)> edges) {
  for (final c in community.toSet()) {
    final members = {for (var i = 0; i < community.length; i++) if (community[i] == c) i};
    final reached = {members.first};
    for (var grew = true; grew;) {
      grew = false;
      for (final (a, b, _) in edges) {
        if (!members.contains(a) || !members.contains(b)) continue;
        if (reached.contains(a) != reached.contains(b)) {
          reached.addAll([a, b]);
          grew = true;
        }
      }
    }
    if (reached.length != members.length) return false;
  }
  return true;
}

List<(int, int, double)> _random(int seed, int n, int count) {
  final r = math.Random(seed);
  return [for (var i = 0; i < count; i++) (r.nextInt(n), r.nextInt(n), 0.45 + r.nextDouble() * 0.55)];
}

void main() {
  group('communities', () {
    test('the same graph gives the same result, whatever order its edges are in', () {
      final edges = _random(1, 200, 600);
      final first = leiden(200, edges);
      expect(leiden(200, edges), first);
      final shuffled = [for (final (a, b, w) in edges) (b, a, w)]..shuffle(math.Random(2));
      expect(leiden(200, shuffled), first);
    });

    test('two dense groups joined by one weak edge are two', () {
      final edges = [..._clique(0, 5), ..._clique(5, 5), (4, 5, 0.1)];
      expect(leiden(10, edges), [0, 0, 0, 0, 0, 1, 1, 1, 1, 1]);
    });

    test('a ring of cliques does not become one giant topic', () {
      final community = leiden(60, _ring(12, 5));
      expect(community, [for (var i = 0; i < 60; i++) i ~/ 5]);
    });

    test('every community is connected', () {
      for (final seed in [3, 4, 5]) {
        final edges = _random(seed, 300, 450);
        expect(_allConnected(leiden(300, edges), edges), isTrue, reason: 'seed $seed');
      }
    });

    test('no nodes, no edges, weights of nothing, loops and lone nodes', () {
      expect(leiden(0, const []), isEmpty);
      expect(leiden(3, const []), [0, 1, 2]);
      expect(leiden(2, const [(0, 1, 0.0)]), [0, 1]);
      expect(leiden(4, const [(0, 0, 2.0), (1, 2, 1.0)]), [0, 1, 1, 2]);
    });

    test('a big graph is grouped', () {
      final edges = _random(6, 6000, 20000);
      final community = leiden(6000, edges);
      expect(community, hasLength(6000));
      expect(community.toSet().length, lessThan(3000));
    });
  });

  group('in the graph', () {
    test('every topic lies in a theme, and a theme holds several topics', () {
      final g = _graph([for (var i = 0; i < 60; i++) 'fact $i'], _ring(12, 5));
      expect(g.clusters, hasLength(12));
      expect(g.clusters.every((c) => c.theme >= 0), isTrue);
      expect(g.clusters.first.theme, 0);
      final themes = {for (final c in g.clusters) c.theme};
      expect(themes.length, inExclusiveRange(1, 12));
    });

    test('an empty graph, and nodes that nothing joins', () {
      expect(_graph(const [], const []).clusters, isEmpty);
      final g = _graph(const ['a', 'b', 'c'], const [(0, 1, 1)]);
      expect(g.nodes.map((n) => n.cluster), [0, 0, -1]);
    });

    test('a topic that is too small is folded into the one it is joined to', () {
      final labels = [for (var i = 0; i < 10; i++) 'fact $i'];
      final edges = [..._clique(0, 4), ..._clique(4, 4), (8, 9, 1.0), (8, 0, 1.0)];
      expect(_graph(labels, edges).clusters.map((c) => c.size), [4, 4, 2]);
      final folded = _graph(labels, edges, minTopicSize: 3);
      expect(folded.clusters.map((c) => c.size), [6, 4]);
      expect(folded.nodes[9].cluster, folded.nodes[0].cluster);
    });
  });

  group('names', () {
    test('a parent that half of the facts share, as it is most often written', () {
      final g = _graph(const ['heap: Insert', 'Heap: Delete', 'Heap: Swim', 'Arrays'], _clique(0, 4));
      expect(g.clusters.single.label, 'Heap');
    });

    test('else the title of the most central member', () {
      final g = _graph(const ['Leaf one', 'Leaf two', 'Centre', 'Leaf three'], const [(2, 0, 1), (2, 1, 1), (2, 3, 1)]);
      expect(g.clusters.single.label, 'Centre');
    });

    test('two topics never have the same name: the smaller takes its central member\'s title', () {
      final g = _graph(const ['Heap: A', 'Heap: B', 'Heap: C', 'Heap: D', 'Heap: X', 'Heap: Y', 'Heap: Z'], [..._clique(0, 4), ..._clique(4, 3)]);
      expect(g.clusters.map((c) => c.label), ['Heap', 'Heap: X']);
    });

    test('without any title the telling words are used', () {
      final g = _graph(const ['', ''], const [(0, 1, 1)], detail: 'zebra');
      expect(g.clusters.single.label, 'zebra');
    });
  });

  group('kept', () {
    KnowledgeGraph graph() => KnowledgeGraph(
          mode: 'facts',
          builtAt: DateTime(2026),
          nodes: [GraphNode(id: 'a', kind: GraphNodeKind.fact, label: 'a', noteId: 'x', cluster: 0), GraphNode(id: 'b', kind: GraphNodeKind.fact, label: 'b', noteId: 'y', cluster: 1)],
          edges: const [],
          clusters: const [GraphCluster(0, 'one', 1, theme: 0), GraphCluster(1, 'two', 1, named: true, theme: 2), GraphCluster(2, 'three', 1), GraphCluster(3, 'four', 1, named: true)],
        );

    test('a theme is written after the named mark; without one the form is the old one', () {
      final written = graph().encode();
      expect((jsonDecode(written) as Map)['clusters'], [
        [0, 'one', 1, 0, 0],
        [1, 'two', 1, 1, 2],
        [2, 'three', 1],
        [3, 'four', 1, 1],
      ]);
      final back = KnowledgeGraph.decode(written)!;
      expect(back.clusters.map((c) => (c.named, c.theme)), [(false, 0), (true, 2), (false, -1), (true, -1)]);
    });

    test('taking a locked note out keeps the themes', () {
      final kept = KnowledgeGraph.decode(graphWithout(graph().encode(), {'x'})!)!;
      expect(kept.clusters.map((c) => (c.label, c.theme)), [('two', 2)]);
    });
  });
}
