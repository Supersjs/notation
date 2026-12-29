import 'dart:typed_data';

/// Concepts and the pages that mention them as one graph, and how near each node is to some of them (personalised PageRank). Pure and
/// the same every time: the edges are walked in the order they were given.

/// The nodes are the concepts, from 0, and after them the pages. The neighbours of node `n` are `neighbour[start[n]]` up to
/// `neighbour[start[n + 1]]`, each with the [share] of what `n` passes on.
class ConceptRankGraph {
  final Int32List start, neighbour;
  final Float64List share;

  const ConceptRankGraph._(this.start, this.neighbour, this.share);

  int get nodes => start.length - 1;

  /// [edges] go both ways; one that is given twice counts twice.
  factory ConceptRankGraph(int nodes, List<(int, int, double)> edges) {
    final start = Int32List(nodes + 1);
    final total = Float64List(nodes);
    for (final (a, b, w) in edges) {
      start[a + 1]++;
      start[b + 1]++;
      total[a] += w;
      total[b] += w;
    }
    for (var i = 0; i < nodes; i++) {
      start[i + 1] += start[i];
    }
    final next = Int32List.fromList(start);
    final neighbour = Int32List(edges.length * 2);
    final share = Float64List(edges.length * 2);
    void put(int from, int to, double weight) {
      final at = next[from]++;
      neighbour[at] = to;
      share[at] = weight / total[from];
    }

    for (final (a, b, w) in edges) {
      put(a, b, w);
      put(b, a, w);
    }
    return ConceptRankGraph._(start, neighbour, share);
  }

  /// How much of a walk that keeps going back to [seeds] is at each node. With [damping] it goes on to a neighbour, else it starts again;
  /// a small one keeps it near the seeds.
  Float64List rank(Iterable<int> seeds, {double damping = 0.5, int rounds = 20}) {
    final from = seeds.toSet();
    var at = Float64List(nodes);
    if (from.isEmpty) return at;
    for (final s in from) {
      at[s] = 1 / from.length;
    }
    var next = Float64List(nodes);
    for (var round = 0; round < rounds; round++) {
      next.fillRange(0, next.length, 0);
      for (final s in from) {
        next[s] = (1 - damping) / from.length;
      }
      for (var n = 0; n < nodes; n++) {
        final has = at[n] * damping;
        if (has == 0) continue;
        for (var e = start[n]; e < start[n + 1]; e++) {
          next[neighbour[e]] += has * share[e];
        }
      }
      final done = at;
      at = next;
      next = done;
    }
    return at;
  }
}
