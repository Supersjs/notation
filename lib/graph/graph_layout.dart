import 'dart:math' as math;
import 'dart:typed_data';

import 'graph_model.dart';

/// Gives every node of [graph] a place. A force-directed layout (Fruchterman-Reingold) that starts from a seed in which each
/// topic has a place of its own on a spiral, so that it settles in few steps; the nodes push each other away only when they are
/// in neighbouring cells of a grid, which keeps a step linear in the number of nodes. Deterministic.
///
/// A graph laid out afresh that has topics first gets a place for each topic (see [_placeTopics]), its nodes begin inside it, and a
/// gentle pull towards that place keeps the topics apart. A graph made again keeps the places its topics have.
///
/// It stops early once the nodes hardly move, and ends with a pass that pushes apart nodes whose dots would touch.
///
/// [start] holds places from an earlier layout, by node id (see [placesOf]). A node found there begins where it was, one that is not
/// begins among its neighbours that are, and the run is gentle (it starts cool), so that a graph made again looks like the one it
/// replaces and only what is new finds its place. Topic hubs are not taken over: their ids are numbers that change between runs.
///
/// [pinned] holds the places of nodes the person pinned (by node id): they are put there and do not move, and the others arrange
/// themselves around them. Nothing is centred then, so that they end exactly where they were pinned.
void layoutGraph(KnowledgeGraph graph, {int iterations = 150, Map<String, (double, double)>? start, Map<String, (double, double)>? pinned}) {
  final n = graph.nodes.length;
  if (n == 0) return;
  final xs = Float64List(n), ys = Float64List(n);
  final random = math.Random(7);
  final side = math.sqrt(n) * 110.0 + 200;
  final k = math.sqrt(side * side / n) * 0.9; // the natural distance of two joined nodes

  // seed: the centre of a topic on a spiral, its nodes around it
  final centres = <int, math.Point<double>>{};
  final clusterCount = graph.clusters.length;
  for (var c = 0; c < clusterCount; c++) {
    final r = k * 2.6 * math.sqrt(c + 0.5);
    final a = c * 2.399963; // the golden angle
    centres[c] = math.Point(r * math.cos(a), r * math.sin(a));
  }
  final inCluster = <int, int>{};
  for (final node in graph.nodes) {
    inCluster[node.cluster] = (inCluster[node.cluster] ?? 0) + 1;
  }
  for (var i = 0; i < n; i++) {
    final node = graph.nodes[i];
    final centre = centres[node.cluster] ?? math.Point(side * 0.6 * (random.nextDouble() - 0.5) * 2, side * 0.6 * (random.nextDouble() - 0.5) * 2);
    final spread = k * math.sqrt((inCluster[node.cluster] ?? 1).toDouble()) * 0.6 + k;
    final a = random.nextDouble() * 2 * math.pi;
    final r = spread * math.sqrt(random.nextDouble());
    xs[i] = centre.x + r * math.cos(a);
    ys[i] = centre.y + r * math.sin(a);
  }
  // (a graph that shares little with the old one is laid out afresh: nothing is worth keeping)
  final radius = _topicRadii(graph, k);
  final topical = radius.length > 1;
  var kept = 0;
  if (start != null) {
    for (final node in graph.nodes) {
      if (node.kind != GraphNodeKind.topic && start.containsKey(node.id)) kept++;
    }
  }
  final gentle = start != null && kept >= n * 0.5;
  var home = <int, (double, double)>{};
  if (topical && !gentle) {
    home = _placeTopics(graph, radius, k);
    for (var i = 0; i < n; i++) {
      final centre = home[graph.nodes[i].cluster];
      if (centre == null) continue;
      final a = random.nextDouble() * 2 * math.pi;
      final r = radius[graph.nodes[i].cluster]! * math.sqrt(random.nextDouble());
      xs[i] = centre.$1 + r * math.cos(a);
      ys[i] = centre.$2 + r * math.sin(a);
    }
  }
  if (gentle) {
    final placed = List<bool>.filled(n, false);
    for (var i = 0; i < n; i++) {
      final node = graph.nodes[i];
      final old = node.kind == GraphNodeKind.topic ? null : start[node.id];
      if (old == null) continue;
      xs[i] = old.$1;
      ys[i] = old.$2;
      placed[i] = true;
    }
    // what is new begins among the placed nodes it is joined to (a few rounds, so that a new node next to a new node follows)
    final next = List<List<int>>.generate(n, (_) => []);
    for (final e in graph.edges) {
      next[e.a].add(e.b);
      next[e.b].add(e.a);
    }
    for (var round = 0; round < 4; round++) {
      final now = List<bool>.of(placed);
      for (var i = 0; i < n; i++) {
        if (placed[i] || graph.nodes[i].kind == GraphNodeKind.topic) continue;
        var sx = 0.0, sy = 0.0, c = 0;
        for (final j in next[i]) {
          if (!now[j] || graph.nodes[j].kind == GraphNodeKind.topic) continue;
          sx += xs[j];
          sy += ys[j];
          c++;
        }
        if (c == 0) continue;
        final a = random.nextDouble() * 2 * math.pi;
        xs[i] = sx / c + k * 0.3 * math.cos(a);
        ys[i] = sy / c + k * 0.3 * math.sin(a);
        placed[i] = true;
      }
    }
  }
  // pinned nodes begin, and stay, where they were pinned
  final fixed = List<bool>.filled(n, false);
  var anyFixed = false;
  if (pinned != null && pinned.isNotEmpty) {
    for (var i = 0; i < n; i++) {
      final node = graph.nodes[i];
      final at = node.kind == GraphNodeKind.topic ? null : pinned[node.id];
      if (at == null) continue;
      xs[i] = at.$1;
      ys[i] = at.$2;
      fixed[i] = true;
      anyFixed = true;
    }
  }
  // the hubs start in the middle of what they hold
  final hubSum = <int, (double, double, int)>{};
  for (final e in graph.edges) {
    for (final (hub, other) in [(e.a, e.b), (e.b, e.a)]) {
      if (graph.nodes[hub].kind == GraphNodeKind.topic || graph.nodes[hub].kind == GraphNodeKind.note) {
        if (graph.nodes[other].kind == GraphNodeKind.fact || graph.nodes[other].kind == GraphNodeKind.note) {
          final s = hubSum[hub] ?? (0.0, 0.0, 0);
          hubSum[hub] = (s.$1 + xs[other], s.$2 + ys[other], s.$3 + 1);
        }
      }
    }
  }
  for (final e in hubSum.entries) {
    xs[e.key] = e.value.$1 / e.value.$3;
    ys[e.key] = e.value.$2 / e.value.$3;
  }

  if (topical && gentle) {
    // (the places the topics have now: the middle of the nodes that were kept)
    final sums = <int, (double, double, int)>{};
    for (var i = 0; i < n; i++) {
      final node = graph.nodes[i];
      if (node.kind == GraphNodeKind.topic || !radius.containsKey(node.cluster) || !start.containsKey(node.id)) continue;
      final s = sums[node.cluster] ?? (0.0, 0.0, 0);
      sums[node.cluster] = (s.$1 + xs[i], s.$2 + ys[i], s.$3 + 1);
    }
    home = {for (final e in sums.entries) e.key: (e.value.$1 / e.value.$3, e.value.$2 / e.value.$3)};
  }
  // what is pinned, and what is joined to it, arranges itself around the pin and not around its topic
  final free = List<bool>.of(fixed);
  if (anyFixed) {
    for (final e in graph.edges) {
      if (fixed[e.a]) free[e.b] = true;
      if (fixed[e.b]) free[e.a] = true;
    }
  }

  final dx = Float64List(n), dy = Float64List(n);
  var temperature = gentle ? k * (topical ? 0.07 : 0.15) : (topical ? k * 1.2 : k * 3);
  if (gentle) iterations = math.min(iterations, 70);
  final cell = k * 2.2;
  for (var step = 0; step < iterations; step++) {
    dx.fillRange(0, n, 0);
    dy.fillRange(0, n, 0);
    // repulsion between nodes in neighbouring cells
    final grid = <int, List<int>>{};
    for (var i = 0; i < n; i++) {
      grid.putIfAbsent(_cellKey((xs[i] / cell).floor(), (ys[i] / cell).floor()), () => []).add(i);
    }
    for (var i = 0; i < n; i++) {
      final cx = (xs[i] / cell).floor(), cy = (ys[i] / cell).floor();
      for (var gx = cx - 1; gx <= cx + 1; gx++) {
        for (var gy = cy - 1; gy <= cy + 1; gy++) {
          final bucket = grid[_cellKey(gx, gy)];
          if (bucket == null) continue;
          for (final j in bucket) {
            if (j <= i) continue;
            var ex = xs[i] - xs[j], ey = ys[i] - ys[j];
            var d2 = ex * ex + ey * ey;
            if (d2 < 0.01) {
              ex = random.nextDouble() - 0.5;
              ey = random.nextDouble() - 0.5;
              d2 = ex * ex + ey * ey + 0.01;
            }
            final d = math.sqrt(d2);
            final f = k * k / d / d; // force / distance, to scale the vector
            dx[i] += ex * f;
            dy[i] += ey * f;
            dx[j] -= ex * f;
            dy[j] -= ey * f;
          }
        }
      }
    }
    // attraction along edges
    for (final e in graph.edges) {
      final ex = xs[e.a] - xs[e.b], ey = ys[e.a] - ys[e.b];
      final d = math.sqrt(ex * ex + ey * ey) + 0.01;
      var f = d / k * (0.4 + e.weight) * (e.kind == GraphEdgeKind.member || e.kind == GraphEdgeKind.source ? 0.8 : 1.0);
      // (a line from one topic to another pulls little, or the topics would run into each other)
      if (topical && graph.nodes[e.a].cluster != graph.nodes[e.b].cluster && !fixed[e.a] && !fixed[e.b]) f *= 0.1;
      dx[e.a] -= ex * f;
      dy[e.a] -= ey * f;
      dx[e.b] += ex * f;
      dy[e.b] += ey * f;
    }
    // a little pull to the middle, so that nodes with no edges do not drift away
    for (var i = 0; i < n; i++) {
      if (home.containsKey(graph.nodes[i].cluster)) continue;
      dx[i] -= xs[i] * 0.01;
      dy[i] -= ys[i] * 0.01;
    }
    // towards its topic's place: gently inside its circle, harder the further out
    for (var i = 0; i < n; i++) {
      if (free[i]) continue;
      final cluster = graph.nodes[i].cluster;
      final centre = home[cluster];
      if (centre == null) continue;
      final ex = centre.$1 - xs[i], ey = centre.$2 - ys[i];
      final out = math.max(0.0, math.sqrt(ex * ex + ey * ey) - radius[cluster]!);
      final f = 0.05 + 2 * out / k;
      dx[i] += ex * f;
      dy[i] += ey * f;
    }
    var moved = 0.0;
    for (var i = 0; i < n; i++) {
      if (fixed[i]) continue;
      final len = math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (len < 1e-9) continue;
      final move = math.min(len, temperature);
      xs[i] += dx[i] / len * move;
      ys[i] += dy[i] / len * move;
      moved += move;
    }
    temperature *= 0.965;
    // settled: on average a node moves less than a hundredth of the distance between two joined ones
    if (step >= 25 && moved / n < k * 0.01) break;
  }
  _pushApart(graph, xs, ys, k, fixed);
  // centred on the middle of the nodes
  var mx = 0.0, my = 0.0;
  for (var i = 0; i < n; i++) {
    mx += xs[i];
    my += ys[i];
  }
  mx /= n;
  my /= n;
  if (anyFixed) {
    mx = 0;
    my = 0;
  }
  for (var i = 0; i < n; i++) {
    graph.nodes[i]
      ..x = xs[i] - mx
      ..y = ys[i] - my;
  }
}

/// The room each topic of [graph] needs, by its number: a circle that holds its members about [k] apart.
Map<int, double> _topicRadii(KnowledgeGraph graph, double k) {
  final members = <int, int>{};
  for (final node in graph.nodes) {
    if (node.cluster >= 0 && node.kind != GraphNodeKind.topic) members[node.cluster] = (members[node.cluster] ?? 0) + 1;
  }
  return {for (final c in graph.clusters) if (members[c.id] case final m?) c.id: k * (0.6 * math.sqrt(m) + 0.5)};
}

/// A place for the middle of each topic: a small force layout of the circles [radius], joined by the summed weight of the lines between
/// their nodes, with topics of one theme drawn together and no two circles on each other. Deterministic.
Map<int, (double, double)> _placeTopics(KnowledgeGraph graph, Map<int, double> radius, double k) {
  final theme = {for (final c in graph.clusters) c.id: c.theme};
  // (those of one theme begin next to each other on the spiral)
  final ids = radius.keys.toList()
    ..sort((a, b) {
      final c = theme[a]!.compareTo(theme[b]!);
      return c != 0 ? c : a.compareTo(b);
    });
  final count = ids.length;
  final at = {for (var i = 0; i < count; i++) ids[i]: i};
  final xs = Float64List(count), ys = Float64List(count);
  var mean = 0.0;
  for (final r in radius.values) {
    mean += r / count;
  }
  for (var i = 0; i < count; i++) {
    final r = mean * 1.6 * math.sqrt(i + 0.5);
    xs[i] = r * math.cos(i * 2.399963);
    ys[i] = r * math.sin(i * 2.399963);
  }
  final sums = <int, double>{};
  for (final e in graph.edges) {
    final a = at[graph.nodes[e.a].cluster], b = at[graph.nodes[e.b].cluster];
    if (a == null || b == null || a == b) continue;
    final key = a < b ? a * count + b : b * count + a;
    sums[key] = (sums[key] ?? 0) + e.weight;
  }
  var strongest = 0.0;
  for (final w in sums.values) {
    strongest = math.max(strongest, w);
  }
  final pulls = [
    for (final e in sums.entries) (e.key ~/ count, e.key % count, 0.05 * e.value / strongest),
    for (var i = 0; i < count; i++)
      for (var j = i + 1; j < count; j++)
        if (theme[ids[i]]! >= 0 && theme[ids[i]] == theme[ids[j]]) (i, j, 0.04),
  ];
  // moves two circles that are on each other apart; whether they were
  bool apart(int i, int j) {
    final need = radius[ids[i]]! + radius[ids[j]]! + k;
    var ex = xs[i] - xs[j], ey = ys[i] - ys[j];
    var d = math.sqrt(ex * ex + ey * ey);
    if (d >= need) return false;
    if (d < 1e-6) {
      ex = math.cos(i * 2.399963 + j);
      ey = math.sin(i * 2.399963 + j);
      d = 1;
    }
    final push = (need - d) / 2 + 0.5;
    xs[i] += ex / d * push;
    ys[i] += ey / d * push;
    xs[j] -= ex / d * push;
    ys[j] -= ey / d * push;
    return true;
  }

  void separate() {
    for (var i = 0; i < count; i++) {
      for (var j = i + 1; j < count; j++) {
        apart(i, j);
      }
    }
  }

  final rounds = count > 300 ? 80 : 200;
  for (var step = 0; step < rounds; step++) {
    for (final (i, j, pull) in pulls) {
      final ex = xs[i] - xs[j], ey = ys[i] - ys[j];
      xs[i] -= ex * pull;
      ys[i] -= ey * pull;
      xs[j] += ex * pull;
      ys[j] += ey * pull;
    }
    for (var i = 0; i < count; i++) {
      xs[i] *= 0.98;
      ys[i] *= 0.98;
    }
    separate();
  }
  for (var round = 0; round < 100; round++) {
    var touched = false;
    for (var i = 0; i < count; i++) {
      for (var j = i + 1; j < count; j++) {
        if (apart(i, j)) touched = true;
      }
    }
    if (!touched) break;
  }
  return {for (var i = 0; i < count; i++) ids[i]: (xs[i], ys[i])};
}

/// The place of every node by id, to give to [layoutGraph] as `start` when the graph is made again.
Map<String, (double, double)> placesOf(KnowledgeGraph graph) => {for (final n in graph.nodes) n.id: (n.x, n.y)};

/// How near two dots (drawn with a radius of 5 times the node's size) may come: they do not touch, with a little air between.
double _clearance(GraphNode a, GraphNode b) => 5.0 * (a.size + b.size) + 4;

/// Moves nodes whose dots overlap apart, each by half of what is missing, until none does (or after 40 rounds). The forces leave
/// such pairs where many nodes crowd the same few cells; this makes the dots readable and the hit test of a tap unambiguous.
void _pushApart(KnowledgeGraph graph, Float64List xs, Float64List ys, double k, List<bool> fixed) {
  final n = graph.nodes.length;
  if (n < 2) return;
  var biggest = 0.0;
  for (final node in graph.nodes) {
    biggest = math.max(biggest, node.size);
  }
  final cell = 10.0 * biggest + 4;
  for (var round = 0; round < 40; round++) {
    final grid = <int, List<int>>{};
    for (var i = 0; i < n; i++) {
      grid.putIfAbsent(_cellKey((xs[i] / cell).floor(), (ys[i] / cell).floor()), () => []).add(i);
    }
    var touching = 0;
    for (var i = 0; i < n; i++) {
      final cx = (xs[i] / cell).floor(), cy = (ys[i] / cell).floor();
      for (var gx = cx - 1; gx <= cx + 1; gx++) {
        for (var gy = cy - 1; gy <= cy + 1; gy++) {
          final bucket = grid[_cellKey(gx, gy)];
          if (bucket == null) continue;
          for (final j in bucket) {
            if (j <= i) continue;
            final need = _clearance(graph.nodes[i], graph.nodes[j]);
            var ex = xs[i] - xs[j], ey = ys[i] - ys[j];
            var d2 = ex * ex + ey * ey;
            if (d2 >= need * need) continue;
            if (d2 < 1e-6) {
              // exactly on top of each other: a fixed direction by index, so that it stays deterministic
              final a = (i * 2.399963) % (2 * math.pi);
              ex = math.cos(a);
              ey = math.sin(a);
              d2 = 1;
            }
            final d = math.sqrt(d2);
            final push = (need - d) / 2 + 0.01;
            // (a pinned dot does not give way: the other one makes room for both)
            final pi = fixed[i] ? 0.0 : (fixed[j] ? 2.0 : 1.0), pj = fixed[j] ? 0.0 : (fixed[i] ? 2.0 : 1.0);
            xs[i] += ex / d * push * pi;
            ys[i] += ey / d * push * pi;
            xs[j] -= ex / d * push * pj;
            ys[j] -= ey / d * push * pj;
            touching++;
          }
        }
      }
    }
    if (touching == 0) break;
  }
}

int _cellKey(int x, int y) => (x + 100000) * 200003 + (y + 100000);
