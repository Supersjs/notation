import 'graph_model.dart';

/// The order to learn a concept in: what it rests on by the `requires` relations of a graph, first things first. Those relations were
/// read from the notes by a model and may run in a circle, so this says which of them it had to leave out.

/// One "[from] requires [to]", both indexes into the graph's nodes, with the words of the notes that say so and the line it is on.
class Need {
  final int from, to;
  final List<GraphEvidence> evidence;
  final GraphEdge edge;

  const Need(this.from, this.to, this.evidence, this.edge);
}

class Prerequisites {
  /// The concept asked about.
  final int of;

  /// Everything it rests on and then itself: each after all that it needs.
  final List<int> order;

  /// The relations the order is made of, and those that do not count for it because they close a loop.
  final List<Need> needs, cuts;

  /// Why each node is there: the relations that need it, in the order of [order]; those of [cuts] for one that has no other.
  final Map<int, List<Need>> neededBy;

  const Prerequisites(this.of, this.order, this.needs, this.cuts, this.neededBy);
}

/// Whether node [i] says of anything that it requires it.
bool hasPrerequisites(Iterable<GraphEdge> edges, int i) {
  for (final e in edges) {
    if (e.a != i && e.b != i) continue;
    for (final r in e.relations) {
      if (r.kind == ConceptRelation.requires && (r.reversed ? e.b : e.a) == i) return true;
    }
  }
  return false;
}

/// What [target] needs, and in which order: everything it can reach by "requires", and itself last, as the question is what comes
/// before it. So a relation that asks for [target] does not count for the order. A loop among the others is cut at its relation with
/// the least evidence: they are taken strongest first, and one that would close a loop with those already taken is left out (it is
/// then the weakest of that loop). A cut changes only the order, never what is listed. The same graph gives the same answer whatever
/// order its lines are in.
Prerequisites prerequisitesOf(List<GraphNode> nodes, List<GraphEdge> edges, int target) {
  final said = <int, Map<int, Need>>{};
  for (final e in edges) {
    for (final r in e.relations) {
      if (r.kind != ConceptRelation.requires) continue;
      final from = r.reversed ? e.b : e.a, to = r.reversed ? e.a : e.b;
      if (from == to) continue;
      final was = (said[from] ??= {})[to];
      said[from]![to] = Need(from, to, was == null ? r.evidence : [...was.evidence, ...r.evidence], e);
    }
  }

  // all that can be reached, however many loops there are on the way
  final found = <int>[target];
  final seen = {target};
  for (var k = 0; k < found.length; k++) {
    for (final to in said[found[k]]?.keys ?? const <int>[]) {
      if (seen.add(to)) found.add(to);
    }
  }
  final all = [for (final i in found) ...?said[i]?.values]..sort((a, b) {
      var c = b.evidence.length.compareTo(a.evidence.length);
      if (c == 0) c = nodes[a.from].id.compareTo(nodes[b.from].id);
      return c != 0 ? c : nodes[a.to].id.compareTo(nodes[b.to].id);
    });
  // (what was found last starts first: most relations then already run the right way)
  final byId = [...found]..sort((a, b) => nodes[a].id.compareTo(nodes[b].id));
  final start = _depthFirst(target, said, byId);
  final line = _Order({for (var k = 0; k < start.length; k++) start[k]: k});
  final kept = <Need>[], cut = <Need>[];
  for (final n in all) {
    (n.to != target && line.add(n.to, n.from) ? kept : cut).add(n);
  }

  final needs = <int, List<Need>>{};
  for (final n in kept) {
    (needs[n.from] ??= []).add(n);
  }
  final depth = <int, int>{};
  for (final i in [...found]..sort((a, b) => line.at[a]!.compareTo(line.at[b]!))) {
    var d = 0;
    for (final n in needs[i] ?? const <Need>[]) {
      final under = depth[n.to]! + 1;
      if (under > d) d = under;
    }
    depth[i] = d;
  }
  int byName(int a, int b) {
    final c = nodes[a].label.toLowerCase().compareTo(nodes[b].label.toLowerCase());
    return c != 0 ? c : nodes[a].id.compareTo(nodes[b].id);
  }

  // (nothing that counts asks for [target], so it can stand last however deep the others are)
  final order = found.sublist(1)..sort((a, b) => depth[a] != depth[b] ? depth[a]!.compareTo(depth[b]!) : byName(a, b));
  order.add(target);
  final place = {for (var k = 0; k < order.length; k++) order[k]: k};
  final neededBy = <int, List<Need>>{};
  for (final n in kept) {
    (neededBy[n.to] ??= []).add(n);
  }
  // (one that only cut relations ask for still says why it is there)
  final counted = {...neededBy.keys, target};
  for (final n in cut) {
    if (!counted.contains(n.to)) (neededBy[n.to] ??= []).add(n);
  }
  for (final list in neededBy.values) {
    list.sort((a, b) => place[a.from]!.compareTo(place[b.from]!));
  }
  return Prerequisites(target, order, kept, cut, neededBy);
}

/// The nodes of [all] as a walk from [target] leaves them: what is needed before what needs it, where there are no loops. Without
/// recursion, so that a long chain does not run out of stack.
List<int> _depthFirst(int target, Map<int, Map<int, Need>> said, List<int> all) {
  final done = <int>[];
  final seen = <int>{};
  for (final root in [target, ...all]) {
    if (!seen.add(root)) continue;
    final stack = [(root, (said[root]?.keys ?? const <int>[]).iterator)];
    while (stack.isNotEmpty) {
      final (node, rest) = stack.last;
      if (rest.moveNext()) {
        final to = rest.current;
        if (seen.add(to)) stack.add((to, (said[to]?.keys ?? const <int>[]).iterator));
      } else {
        stack.removeLast();
        done.add(node);
      }
    }
  }
  return done;
}

/// An order of nodes that is kept right while relations are added one at a time (Pearce and Kelly): only what lies between the two
/// ends of a new one is looked at, so thousands of them are quick.
class _Order {
  /// The place of each node.
  final Map<int, int> at;
  final Map<int, List<int>> _after = {}, _before = {};

  _Order(this.at);

  /// Puts [x] before [y], or says no when [y] already comes before [x] by the relations taken.
  bool add(int x, int y) {
    final low = at[y]!, high = at[x]!;
    if (high > low) {
      final later = <int>[y];
      final met = {y};
      for (var k = 0; k < later.length; k++) {
        for (final n in _after[later[k]] ?? const <int>[]) {
          if (n == x) return false;
          if (at[n]! < high && met.add(n)) later.add(n);
        }
      }
      final earlier = <int>[x];
      final back = {x};
      for (var k = 0; k < earlier.length; k++) {
        for (final n in _before[earlier[k]] ?? const <int>[]) {
          if (at[n]! > low && back.add(n)) earlier.add(n);
        }
      }
      earlier.sort((a, b) => at[a]!.compareTo(at[b]!));
      later.sort((a, b) => at[a]!.compareTo(at[b]!));
      final moved = [...earlier, ...later];
      final places = [for (final n in moved) at[n]!]..sort();
      for (var k = 0; k < moved.length; k++) {
        at[moved[k]] = places[k];
      }
    }
    (_after[x] ??= []).add(y);
    (_before[y] ??= []).add(x);
    return true;
  }
}
