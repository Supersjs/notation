import 'graph_model.dart';

/// Which lines of a graph are drawn, and which nodes stand around one of them. Pure, so that it can be kept per graph and tested.

/// The lines of [edges] worth drawing between [nodes] nodes: every line that was written down (all kinds but similarity), and of the
/// similar ones a strongest spanning forest (so that nothing that hangs together comes apart) plus the [perNode] strongest of each node.
/// The order of [edges] is kept.
List<GraphEdge> skeletonOf(int nodes, List<GraphEdge> edges, {int perNode = 2}) {
  final similar = [for (var i = 0; i < edges.length; i++) if (edges[i].kind == GraphEdgeKind.similar) i]
    ..sort((x, y) {
      final c = edges[y].weight.compareTo(edges[x].weight);
      return c != 0 ? c : x.compareTo(y);
    });
  final keep = <int>{};
  final taken = List<int>.filled(nodes, 0);
  final parent = List<int>.generate(nodes, (i) => i);
  int root(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  // (strongest first: the first to join two parts are the forest, the first to reach a node are its strongest)
  for (final i in similar) {
    final e = edges[i];
    final a = root(e.a), b = root(e.b);
    if (a != b) {
      parent[a] = b;
      keep.add(i);
    }
    if (taken[e.a] < perNode || taken[e.b] < perNode) keep.add(i);
    taken[e.a]++;
    taken[e.b]++;
  }
  return [for (var i = 0; i < edges.length; i++) if (edges[i].kind != GraphEdgeKind.similar || keep.contains(i)) edges[i]];
}

/// The node [at] of [g] with the nodes joined to it by [edges], and with 2 [steps] theirs as well. The second step does not go through
/// the node of a topic or of a note in a graph of facts: it is joined to so much that everything would show.
Set<int> neighbourhood(KnowledgeGraph g, List<GraphEdge> edges, int at, int steps) {
  bool hub(int i) => g.nodes[i].kind == GraphNodeKind.topic || (g.nodes[i].kind == GraphNodeKind.note && g.mode == 'facts');
  final out = {at, for (final e in edges) if (e.a == at) e.b else if (e.b == at) e.a};
  if (steps > 1) {
    final through = {for (final i in out) if (i != at && !hub(i)) i};
    for (final e in edges) {
      if (through.contains(e.a)) out.add(e.b);
      if (through.contains(e.b)) out.add(e.a);
    }
  }
  return out;
}
