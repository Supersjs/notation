import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/graph/graph_model.dart';
import 'package:notes/graph/prerequisites.dart';

/// Nodes named by their place in [names], and one line per "a requires b" of [needs], with that much evidence.
(List<GraphNode>, List<GraphEdge>) _graph(List<String> names, List<(int, int, int)> needs) => (
      [for (var i = 0; i < names.length; i++) GraphNode(id: 'c:$i', kind: GraphNodeKind.concept, label: names[i])],
      [
        for (final (a, b, much) in needs)
          GraphEdge(a, b, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, evidence: [for (var k = 0; k < much; k++) GraphEvidence(noteId: 'n', page: k, quote: 'q$k')])]),
      ],
    );

/// Every concept comes after all that it needs.
void _inOrder(Prerequisites p) {
  final at = {for (var k = 0; k < p.order.length; k++) p.order[k]: k};
  for (final n in p.needs) {
    expect(at[n.to], lessThan(at[n.from]!), reason: '${n.from} requires ${n.to}');
  }
}

void main() {
  test('what a concept rests on comes first things first, and the concept last', () {
    final (nodes, edges) = _graph(['Heap', 'Tree', 'Array', 'Node', 'Other'], [(0, 1, 1), (0, 2, 1), (1, 3, 1), (4, 0, 1)]);
    final p = prerequisitesOf(nodes, edges, 0);
    expect(p.order, [2, 3, 1, 0], reason: 'foundations by name, then what needs them; what needs the concept is not in it');
    expect(p.cuts, isEmpty);
    expect(p.neededBy[3]!.single.from, 1);
    expect(p.neededBy[0], isNull);
    expect(hasPrerequisites(edges, 0), isTrue);
    expect(hasPrerequisites(edges, 3), isFalse);
    _inOrder(p);
  });

  test('a loop is cut at the relation with the least evidence, and it says which', () {
    final (nodes, edges) = _graph(['A', 'B', 'C'], [(0, 1, 3), (1, 2, 2), (2, 0, 1)]);
    final p = prerequisitesOf(nodes, edges, 0);
    expect(p.order, [2, 1, 0]);
    expect([for (final n in p.cuts) (n.from, n.to)], [(2, 0)]);
    _inOrder(p);
  });

  test('the concept asked about is last, so what asks for it back does not count, however much says so', () {
    final (nodes, edges) = _graph(['A', 'B'], [(0, 1, 1), (1, 0, 3)]);
    for (final (asked, other) in [(0, 1), (1, 0)]) {
      final p = prerequisitesOf(nodes, edges, asked);
      expect(p.order, [other, asked]);
      expect([for (final n in p.cuts) (n.from, n.to)], [(other, asked)]);
      expect(p.neededBy[other]!.single.from, asked);
      expect(p.neededBy[asked], isNull);
    }
  });

  test('what only a cut relation asks for is still listed, with its words', () {
    // (B requires C is the weakest of the loop between them, and the only way to C)
    final (nodes, edges) = _graph(['A', 'B', 'C'], [(0, 1, 2), (1, 2, 1), (2, 1, 3)]);
    final p = prerequisitesOf(nodes, edges, 0);
    expect(p.order, [1, 2, 0]);
    expect([for (final n in p.cuts) (n.from, n.to)], [(1, 2)]);
    expect(p.neededBy[2]!.single.from, 1);
    expect(p.neededBy[2]!.single.evidence, hasLength(1));
    expect(p.neededBy[1]!.map((n) => n.from), [2, 0], reason: 'the relations that count, in the order of the list');
    _inOrder(p);
  });

  test('on random graphs, all that can be reached is listed, the one asked about last, and every used relation in order', () {
    final random = Random(7);
    for (var round = 0; round < 400; round++) {
      final size = 2 + random.nextInt(14);
      final said = <(int, int)>{};
      for (var k = random.nextInt(size * 3); k > 0; k--) {
        final a = random.nextInt(size), b = random.nextInt(size);
        if (a != b) said.add((a, b));
      }
      final (nodes, edges) = _graph([for (var i = 0; i < size; i++) 'c$i'], [for (final (a, b) in said) (a, b, 1 + random.nextInt(3))]);
      final target = random.nextInt(size);
      final reachable = {target};
      for (var grew = true; grew;) {
        grew = false;
        for (final (a, b) in said) {
          if (reachable.contains(a) && reachable.add(b)) grew = true;
        }
      }
      final p = prerequisitesOf(nodes, edges, target);
      expect(p.order.length, reachable.length, reason: 'round $round');
      expect(p.order.toSet().containsAll(reachable), isTrue, reason: 'round $round');
      expect(p.order.last, target, reason: 'round $round');
      _inOrder(p);
      expect(p.needs.length + p.cuts.length, said.where((s) => reachable.contains(s.$1)).length, reason: 'round $round');
      for (final i in p.order) {
        if (i != target) expect(p.neededBy[i]?.length ?? 0, isNot(0), reason: 'round $round: why $i is there');
      }
      expect(prerequisitesOf(nodes, edges.reversed.toList(), target).order, p.order, reason: 'round $round');
    }
  });

  test('a relation said the other way round along a line counts from its own side', () {
    final (nodes, _) = _graph(['A', 'B'], const []);
    const edges = [GraphEdge(0, 1, 1, GraphEdgeKind.relation, [GraphRelation(ConceptRelation.requires, reversed: true), GraphRelation(ConceptRelation.partOf)])];
    expect(prerequisitesOf(nodes, edges, 1).order, [0, 1]);
    expect(prerequisitesOf(nodes, edges, 0).order, [0]);
  });

  test('the same graph gives the same order whatever order its lines are in', () {
    final (nodes, edges) = _graph(['A', 'B', 'C', 'D'], [(0, 1, 1), (1, 2, 1), (2, 0, 1), (0, 3, 1), (3, 1, 1)]);
    final p = prerequisitesOf(nodes, edges, 0), q = prerequisitesOf(nodes, edges.reversed.toList(), 0);
    expect(q.order, p.order);
    expect([for (final n in q.cuts) (n.from, n.to)], [for (final n in p.cuts) (n.from, n.to)]);
    _inOrder(p);
  });

  test('thousands of concepts in a long chain with loops are put in order', () {
    const count = 5000;
    final (nodes, edges) = _graph([for (var i = 0; i < count; i++) 'c$i'], [
      for (var i = 0; i + 1 < count; i++) (i, i + 1, 2),
      for (var i = 50; i < count; i += 50) (i, i - 50, 1),
    ]);
    final p = prerequisitesOf(nodes, edges, 0);
    expect(p.order, [for (var i = count - 1; i >= 0; i--) i]);
    expect(p.cuts, hasLength(99));
  });
}
