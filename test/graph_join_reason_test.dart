import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/join_reason.dart';

void main() {
  GraphNode node(String id, String label, [String detail = '', GraphNodeKind kind = GraphNodeKind.fact]) => GraphNode(id: id, kind: kind, label: label, detail: detail);

  KnowledgeGraph graphOf(List<GraphNode> nodes, [List<GraphEdge> edges = const []]) => KnowledgeGraph(mode: 'facts', builtAt: DateTime(2026), nodes: nodes, edges: edges, clusters: const []);

  const similar = GraphEdge(0, 1, 0.8, GraphEdgeKind.similar);

  test('the words both say are told, the rarest first, at most three', () {
    final g = graphOf([
      node('a', 'Heap', 'sift swim sink order priority'),
      node('b', 'Priority queue', 'a heap: swim, sink and order'),
      node('c', 'Sorting', 'order of the keys, sink'),
      node('d', 'Trees', 'order'),
      node('e', 'Graphs', 'edges'),
      node('f', 'Stacks', 'last in, first out'),
      node('g', 'Lists', 'nodes and pointers'),
      node('h', 'Hashing', 'buckets'),
    ]);
    final r = JoinReasons(g).of(similar);
    expect(r.kind, JoinKind.sharedWords);
    // (heap, priority and swim are said by these two only, the names before the rest; sink by three nodes, order by four)
    expect(r.words, ['heap', 'priority', 'swim']);
  });

  test('a word said by fewer nodes comes before one in a name', () {
    final g = graphOf([node('a', 'Cell', 'ribosome'), node('b', 'Cell wall', 'ribosome'), node('c', 'Cell count'), node('d', 'x1x'), node('e', 'y1y'), node('f', 'z1z')]);
    expect(JoinReasons(g).of(similar).words, ['ribosome', 'cell']);
  });

  test('a word every node has is not given', () {
    final g = graphOf([node('a', 'Heap', 'algorithm'), node('b', 'Heapsort', 'algorithm heap'), node('c', 'Quicksort', 'algorithm'), node('d', 'Merge', 'algorithm')]);
    expect(JoinReasons(g).of(similar).words, ['heap']);
  });

  test('topic nodes are not counted', () {
    final g = graphOf([node('a', 'Heap'), node('b', 'heap order'), node('c', 'Stack'), node('t', 'heap', '', GraphNodeKind.topic), node('u', 'heap', '', GraphNodeKind.topic)]);
    expect(JoinReasons(g).of(similar).words, ['heap']);
  });

  test('nothing in common leaves the meaning', () {
    final g = graphOf([node('a', 'Heap', 'a tree kept in an array'), node('b', 'Priority queue', 'serves the largest first')]);
    final r = JoinReasons(g).of(similar);
    expect(r.kind, JoinKind.similarMeaning);
    expect(r.words, isEmpty);
  });

  test('every other kind of line says itself', () {
    final g = graphOf([node('a', 'Heap'), node('b', 'Heap')]);
    final reasons = JoinReasons(g);
    const expected = {
      GraphEdgeKind.link: JoinKind.linked,
      GraphEdgeKind.cites: JoinKind.sameSource,
      GraphEdgeKind.contradicts: JoinKind.differentNumbers,
      GraphEdgeKind.user: JoinKind.userLink,
      GraphEdgeKind.member: JoinKind.inTopic,
      GraphEdgeKind.source: JoinKind.fromNote,
      GraphEdgeKind.relation: JoinKind.stated,
    };
    expect(expected.keys.toSet(), GraphEdgeKind.values.toSet().difference({GraphEdgeKind.similar}));
    for (final e in expected.entries) {
      final r = reasons.of(GraphEdge(0, 1, 1, e.key));
      expect(r.kind, e.value, reason: e.key.name);
      expect(r.words, isEmpty);
    }
  });
}
