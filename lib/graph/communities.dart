import 'dart:math' as math;
import 'dart:typed_data';

/// How fine the topics are: 1 is plain modularity. A higher number gives more and smaller ones. Not tuned on real notes.
const topicResolution = 1.0;

/// How fine the themes (groups of topics) are: lower than [topicResolution], so that a theme holds several topics. Not tuned on real
/// notes.
const themeResolution = 0.3;

/// Differences in modularity gain below this are ties (they are rounding, not a reason to move).
const _tie = 1e-9;

/// The communities of the undirected graph of the nodes 0 to [n] - 1 with the weighted [edges], by the Leiden algorithm (modularity with
/// [resolution]). The result is the community of each node, numbered from 0 in the order of their first node. Every community is
/// connected. Nothing is random: the same graph gives the same result, whatever order its edges are listed in. An edge listed twice
/// counts with both weights; one whose weight is not above zero is left out.
List<int> leiden(int n, Iterable<(int, int, double)> edges, {double resolution = topicResolution}) {
  final whole = _Graph.of(n, edges);
  if (whole.total <= 0) return List<int>.generate(n, (i) => i);
  var graph = whole;
  var start = Int32List.fromList(List<int>.generate(n, (i) => i));
  // which node of the current (aggregated) graph each of the first nodes is in
  final at = Int32List.fromList(start);
  while (true) {
    final community = _moveNodes(graph, start, resolution);
    // every node on its own: there is nothing left to take together
    if (_numbered(community).$2 == graph.n) return _connected(whole, [for (var i = 0; i < n; i++) community[at[i]]]);
    var (parts, size) = _numbered(_refine(graph, community, resolution));
    // (nothing was joined by the refinement: the communities themselves are taken together, so that every level is smaller)
    if (size == graph.n) (parts, size) = _numbered(community);
    final next = Int32List(size);
    for (var v = 0; v < graph.n; v++) {
      next[parts[v]] = community[v];
    }
    for (var i = 0; i < n; i++) {
      at[i] = parts[at[i]];
    }
    graph = graph.aggregate(parts, size);
    start = _numbered(next).$1;
  }
}

/// The theme of each of the [topics] topics: [leiden] on the graph whose nodes are the topics, joined by the sum of the [edges] between
/// their members ([topicOf] says which topic a node is in, -1 for none). The weight inside a topic stays with it, so that a big, dense
/// topic is not swallowed as easily. Every topic is in exactly one theme; themes are numbered in the order of their first topic.
List<int> themesOf(List<int> topicOf, int topics, Iterable<(int, int, double)> edges, {double resolution = themeResolution}) => leiden(topics, [
      for (final (a, b, w) in edges)
        if (topicOf[a] >= 0 && topicOf[b] >= 0) (topicOf[a], topicOf[b], w),
    ], resolution: resolution);

/// A graph as lists of numbers: the neighbours of v are `to[start[v]]` to `to[start[v + 1] - 1]`. A loop of a node to itself is in
/// [loop] (it counts twice in [degree]), not among its neighbours.
class _Graph {
  final int n;
  final Int32List start, to;
  final Float64List weight, loop, degree;

  /// The sum of all degrees (twice the weight of all edges).
  final double total;

  _Graph._(this.n, this.start, this.to, this.weight, this.loop, this.degree, this.total);

  factory _Graph.of(int n, Iterable<(int, int, double)> edges) {
    final sorted = [
      for (final (a, b, w) in edges)
        if (w > 0) (math.min(a, b), math.max(a, b), w),
    ]..sort((x, y) {
        var c = x.$1.compareTo(y.$1);
        if (c == 0) c = x.$2.compareTo(y.$2);
        return c != 0 ? c : x.$3.compareTo(y.$3);
      });
    final loop = Float64List(n);
    final count = Int32List(n + 1);
    for (final (a, b, w) in sorted) {
      if (a == b) {
        loop[a] += w;
      } else {
        count[a + 1]++;
        count[b + 1]++;
      }
    }
    for (var v = 0; v < n; v++) {
      count[v + 1] += count[v];
    }
    final to = Int32List(count[n]);
    final weight = Float64List(count[n]);
    final fill = Int32List.fromList(count);
    final degree = Float64List(n);
    for (var v = 0; v < n; v++) {
      degree[v] = 2 * loop[v];
    }
    // (sorted edges leave every node's neighbours in rising order)
    for (final (a, b, w) in sorted) {
      if (a == b) continue;
      to[fill[a]] = b;
      weight[fill[a]++] = w;
      to[fill[b]] = a;
      weight[fill[b]++] = w;
      degree[a] += w;
      degree[b] += w;
    }
    var total = 0.0;
    for (var v = 0; v < n; v++) {
      total += degree[v];
    }
    return _Graph._(n, count, to, weight, loop, degree, total);
  }

  /// The graph whose nodes are the [size] groups that [parts] puts the nodes in.
  _Graph aggregate(Int32List parts, int size) => _Graph.of(size, [
        for (var v = 0; v < n; v++) ...[
          if (loop[v] > 0) (parts[v], parts[v], loop[v]),
          for (var e = start[v]; e < start[v + 1]; e++)
            if (to[e] > v) (parts[v], parts[to[e]], weight[e]),
        ],
      ]);
}

/// [labels] renumbered from 0 in the order they first appear, and how many there are. (A label may be higher than there are labels: those
/// of an aggregated graph are still the numbers of the bigger one before it.)
(Int32List, int) _numbered(Int32List labels) {
  final most = labels.fold(-1, math.max) + 1;
  final number = Int32List(most)..fillRange(0, most, -1);
  final result = Int32List(labels.length);
  var next = 0;
  for (var i = 0; i < labels.length; i++) {
    var c = number[labels[i]];
    if (c < 0) c = number[labels[i]] = next++;
    result[i] = c;
  }
  return (result, next);
}

/// Local moving: from the communities of [start], nodes are taken from a queue and each goes where the modularity gains most. The
/// neighbours of a node that moved are looked at again. A node only moves for a real gain (so this ends), ties going to the smaller
/// community number.
Int32List _moveNodes(_Graph g, Int32List start, double resolution) {
  final n = g.n;
  final community = Int32List.fromList(start);
  final total = Float64List(n);
  final size = Int32List(n);
  for (var v = 0; v < n; v++) {
    total[community[v]] += g.degree[v];
    size[community[v]]++;
  }
  final empty = <int>[for (var c = n - 1; c >= 0; c--) if (size[c] == 0) c];
  final queue = Int32List.fromList(List<int>.generate(n, (i) => i));
  final waiting = Uint8List(n)..fillRange(0, n, 1);
  var head = 0, length = n;
  final links = Float64List(n);
  final seen = Uint8List(n);
  final near = <int>[];
  while (length > 0) {
    final v = queue[head];
    head = (head + 1) % n;
    length--;
    waiting[v] = 0;
    final old = community[v];
    near.clear();
    for (var e = g.start[v]; e < g.start[v + 1]; e++) {
      final c = community[g.to[e]];
      if (seen[c] == 0) {
        seen[c] = 1;
        near.add(c);
      }
      links[c] += g.weight[e];
    }
    final degree = g.degree[v];
    total[old] -= degree;
    size[old]--;
    final share = resolution * degree / g.total;
    final stay = links[old] - share * total[old];
    var best = old;
    var gain = stay;
    for (final c in near) {
      if (c == old) continue;
      final here = links[c] - share * total[c];
      if (here > gain + _tie || (best != old && here >= gain - _tie && c < best)) {
        best = c;
        gain = here;
      }
    }
    // (better alone than anywhere: possible only when it leaves others behind, so a free number exists)
    if (gain < -_tie && size[old] > 0) best = empty.removeLast();
    for (final c in near) {
      links[c] = 0;
      seen[c] = 0;
    }
    community[v] = best;
    total[best] += degree;
    size[best]++;
    if (best == old) continue;
    if (size[old] == 0) empty.add(old);
    for (var e = g.start[v]; e < g.start[v + 1]; e++) {
      final u = g.to[e];
      if (waiting[u] == 1 || community[u] == best) continue;
      waiting[u] = 1;
      queue[(head + length) % n] = u;
      length++;
    }
  }
  return community;
}

/// Refinement: inside each community of [community], from every node on its own, a node that is still alone joins the part it gains
/// most with. Only nodes and parts that are well joined to the rest of their community take part, which is what keeps a badly joined
/// community from being carried on as one.
Int32List _refine(_Graph g, Int32List community, double resolution) {
  final n = g.n;
  final part = Int32List.fromList(List<int>.generate(n, (i) => i));
  final whole = Float64List(n);
  final total = Float64List(n);
  final size = Int32List(n)..fillRange(0, n, 1);
  // the weight from each part to the rest of its community
  final outside = Float64List(n);
  for (var v = 0; v < n; v++) {
    whole[community[v]] += g.degree[v];
    total[v] = g.degree[v];
    for (var e = g.start[v]; e < g.start[v + 1]; e++) {
      if (community[g.to[e]] == community[v]) outside[v] += g.weight[e];
    }
  }
  bool wellJoined(int p, double all) => outside[p] >= resolution * total[p] * (all - total[p]) / g.total - _tie;
  final links = Float64List(n);
  final seen = Uint8List(n);
  final near = <int>[];
  for (var v = 0; v < n; v++) {
    if (part[v] != v || size[v] != 1) continue;
    final all = whole[community[v]];
    if (!wellJoined(v, all)) continue;
    near.clear();
    for (var e = g.start[v]; e < g.start[v + 1]; e++) {
      final u = g.to[e];
      if (community[u] != community[v]) continue;
      final p = part[u];
      if (seen[p] == 0) {
        seen[p] = 1;
        near.add(p);
      }
      links[p] += g.weight[e];
    }
    final share = resolution * g.degree[v] / g.total;
    var best = v;
    var gain = 0.0;
    for (final p in near) {
      if (!wellJoined(p, all)) continue;
      final here = links[p] - share * total[p];
      if (here > gain + _tie || (best != v && here >= gain - _tie && p < best)) {
        best = p;
        gain = here;
      }
    }
    if (best != v) {
      outside[best] += outside[v] - 2 * links[best];
      total[best] += total[v];
      size[best]++;
      size[v] = 0;
      part[v] = best;
    }
    for (final p in near) {
      links[p] = 0;
      seen[p] = 0;
    }
  }
  return part;
}

/// [labels] with every community that is in several pieces split into them, numbered in the order of their first node.
List<int> _connected(_Graph g, List<int> labels) {
  final result = List<int>.filled(g.n, -1);
  final stack = <int>[];
  var next = 0;
  for (var first = 0; first < g.n; first++) {
    if (result[first] >= 0) continue;
    result[first] = next;
    stack.add(first);
    while (stack.isNotEmpty) {
      final v = stack.removeLast();
      for (var e = g.start[v]; e < g.start[v + 1]; e++) {
        final u = g.to[e];
        if (result[u] >= 0 || labels[u] != labels[first]) continue;
        result[u] = next;
        stack.add(u);
      }
    }
    next++;
  }
  return result;
}
