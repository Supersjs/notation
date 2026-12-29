import 'dart:math' as math;

import 'graph_filter.dart';
import 'graph_model.dart';
import 'graph_skeleton.dart';

/// A big graph seen from far: a bubble for each topic and a line between topics that are joined. Pure, worked out once per graph, filter
/// result and size of the view.

/// The most nodes a graph shows as they are; a bigger one with enough topics opens on its overview.
const overviewNodes = 60;

/// The fewest topics an overview makes sense with.
const overviewTopics = 3;

/// Whether what [f] shows of [g] is too much to open on its nodes and has topics to gather them in.
bool hasOverview(KnowledgeGraph g, FilteredGraph f) {
  if (f.count(g) <= overviewNodes) return false;
  final topics = <int>{};
  for (var i = 0; i < g.nodes.length; i++) {
    final n = g.nodes[i];
    if (n.cluster >= 0 && n.kind != GraphNodeKind.topic && f.shows(i)) topics.add(n.cluster);
  }
  return topics.length >= overviewTopics;
}

/// A topic of the overview, at [x], [y] in the places of the graph.
class TopicBubble {
  final int topic;
  final double x, y, radius;

  /// The nodes shown of the topic (not its own node).
  final List<int> members;

  const TopicBubble(this.topic, this.x, this.y, this.radius, this.members);
}

/// The lines between two topics, as one: [a] and [b] are places in [GraphOverview.bubbles], [weight] the sum of theirs.
class TopicLink {
  final int a, b;
  final double weight;

  const TopicLink(this.a, this.b, this.weight);
}

class GraphOverview {
  final List<TopicBubble> bubbles;
  final List<TopicLink> links;

  /// The nodes shown that are in no topic.
  final List<int> loose;

  /// What the bubbles and loose nodes take.
  final double left, top, right, bottom;

  const GraphOverview(this.bubbles, this.links, this.loose, this.left, this.top, this.right, this.bottom);
}

/// The overview of what [f] shows of [g]. [pixel] is how much of the graph's places one pixel of the screen covers when all of it is in
/// view: the sizes of the bubbles and the room between them (for their names) follow it, and [width] and [height] are the view, in
/// pixels, so that many topics get smaller bubbles.
GraphOverview buildOverview(KnowledgeGraph g, FilteredGraph f, {required double pixel, double width = 800, double height = 600}) {
  final members = <int, List<int>>{};
  final loose = <int>[];
  for (var i = 0; i < g.nodes.length; i++) {
    final n = g.nodes[i];
    if (n.kind == GraphNodeKind.topic || !f.shows(i)) continue;
    if (n.cluster < 0) {
      loose.add(i);
    } else {
      (members[n.cluster] ??= []).add(i);
    }
  }
  final topics = members.keys.toList()..sort();
  final count = topics.length;
  final xs = List<double>.filled(count, 0), ys = List<double>.filled(count, 0), rs = List<double>.filled(count, 0);
  var biggest = 1;
  for (final t in topics) {
    biggest = math.max(biggest, members[t]!.length);
  }
  // (in pixels: the area grows with the members, the biggest is at most 72 across the middle, and together they leave the view half free)
  double px(int m) => 10 + 6 * math.sqrt(m);
  var scale = math.min(1.0, 72 / px(biggest));
  var area = 0.0;
  for (final t in topics) {
    final r = px(members[t]!.length) * scale + 14;
    area += math.pi * r * r;
  }
  if (area > 0.5 * width * height) scale *= math.max(0.35, math.sqrt(0.5 * width * height / area));
  for (var i = 0; i < count; i++) {
    final m = members[topics[i]]!;
    for (final j in m) {
      xs[i] += g.nodes[j].x / m.length;
      ys[i] += g.nodes[j].y / m.length;
    }
    rs[i] = px(m.length) * scale * pixel;
  }
  _apart(xs, ys, rs, 30 * pixel);

  final at = {for (var i = 0; i < count; i++) topics[i]: i};
  final sums = <int, double>{};
  for (final e in f.edges) {
    final a = at[g.nodes[e.a].cluster], b = at[g.nodes[e.b].cluster];
    if (a == null || b == null || a == b) continue;
    final key = a < b ? a * count + b : b * count + a;
    sums[key] = (sums[key] ?? 0) + e.weight;
  }
  final between = [for (final k in sums.keys.toList()..sort()) GraphEdge(k ~/ count, k % count, sums[k]!, GraphEdgeKind.similar)];
  final links = [for (final e in skeletonOf(count, between, perNode: 3)) TopicLink(e.a, e.b, e.weight)];

  var left = double.infinity, top = double.infinity, right = -double.infinity, bottom = -double.infinity;
  void cover(double x, double y, double r) {
    left = math.min(left, x - r);
    right = math.max(right, x + r);
    top = math.min(top, y - r);
    bottom = math.max(bottom, y + r);
  }

  for (var i = 0; i < count; i++) {
    // (with room under it for its name)
    cover(xs[i], ys[i], rs[i]);
    cover(xs[i], ys[i] + rs[i], 34 * pixel);
    cover(xs[i], ys[i], 60 * pixel);
  }
  for (final i in loose) {
    cover(g.nodes[i].x, g.nodes[i].y, 8 * pixel);
  }
  if (count == 0 && loose.isEmpty) left = top = right = bottom = 0;
  return GraphOverview([for (var i = 0; i < count; i++) TopicBubble(topics[i], xs[i], ys[i], rs[i], members[topics[i]]!)], links, loose, left, top, right, bottom);
}

/// Moves circles apart until none comes nearer to another than [gap].
void _apart(List<double> xs, List<double> ys, List<double> rs, double gap) {
  final n = xs.length;
  for (var round = 0; round < 200; round++) {
    var touching = false;
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final need = rs[i] + rs[j] + gap;
        var dx = xs[i] - xs[j], dy = ys[i] - ys[j];
        var d = math.sqrt(dx * dx + dy * dy);
        if (d >= need) continue;
        if (d < 1e-6) {
          dx = math.cos(i * 2.399963 + j);
          dy = math.sin(i * 2.399963 + j);
          d = 1;
        }
        final push = (need - d) / 2 + gap * 0.01;
        xs[i] += dx / d * push;
        ys[i] += dy / d * push;
        xs[j] -= dx / d * push;
        ys[j] -= dy / d * push;
        touching = true;
      }
    }
    if (!touching) return;
  }
  // (a crowd that would not settle is spread out as a whole, which keeps its shape)
  var factor = 1.0;
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final d = math.sqrt((xs[i] - xs[j]) * (xs[i] - xs[j]) + (ys[i] - ys[j]) * (ys[i] - ys[j]));
      if (d > 1e-6) factor = math.max(factor, (rs[i] + rs[j] + gap) / d);
    }
  }
  for (var i = 0; i < n; i++) {
    xs[i] *= factor;
    ys[i] *= factor;
  }
}
