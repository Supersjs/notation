import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../graph/graph_filter.dart';
import '../graph/graph_model.dart';

/// The colour of the nodes of topic [cluster] (grey for one in none), the same in the picture and beside it.
Color graphClusterColor(int cluster, Brightness brightness) {
  if (cluster < 0) return brightness == Brightness.dark ? const Color(0xFF9AA0A6) : const Color(0xFF80868B);
  final hue = (cluster * 47.0 + 12) % 360;
  return HSLColor.fromAHSL(1, hue, 0.62, brightness == Brightness.dark ? 0.62 : 0.46).toColor();
}

bool _sameSet(Set<int>? a, Set<int>? b) => a == null || b == null ? a == b : a.length == b.length && a.containsAll(b);

/// Draws the picture of a graph: the lines, the nodes and as many labels as fit without lying on each other.
class GraphPainter extends CustomPainter {
  final KnowledgeGraph graph;
  final FilteredGraph filtered;
  final Offset origin;
  final TransformationController controller;
  final int? selected;
  final Set<int>? lit;
  final ColorScheme scheme;
  final Brightness brightness;

  /// Nodes that are new, or changed, against what the graph is compared with (ringed), when it is compared.
  final Set<int>? added, changed;

  /// With the "What I know" lens: the colour of each topic's nodes (by recall), and the topics that are dimmed (not in the plan chosen).
  final Map<int, Color>? tint;
  final Set<int>? faded;

  /// While editing: counts the steps of a drag, the link being drawn and the node chosen to link from.
  final int moves;
  final ({Offset from, Offset to})? line;
  final String? linkFrom;
  final Size viewport;
  final Map<String, TextPainter> labels;

  GraphPainter(this.graph, this.filtered, this.origin, this.controller, this.selected, this.lit, this.scheme, this.brightness, {required this.viewport, required this.labels, this.added, this.changed, this.tint, this.faded, this.moves = 0, this.line, this.linkFrom}) : super(repaint: controller);

  /// The nodes from the biggest to the smallest, worked out once per graph (the painter is made again at every change, and paints at every pan).
  static final _importance = Expando<List<int>>();

  TextPainter _label(String text, double size, Color color, {bool bold = false}) {
    final key = '$text|${size.round()}|${color.toARGB32()}|$bold';
    return labels.putIfAbsent(key, () {
      if (labels.length >= 800) {
        for (final tp in labels.values) {
          tp.dispose();
        }
        labels.clear();
      }
      return TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: size, color: color, fontWeight: bold ? FontWeight.bold : FontWeight.normal),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: size * 14);
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = controller.value.getMaxScaleOnAxis();
    Rect? vis;
    if (!viewport.isEmpty) {
      final inv = Matrix4.tryInvert(controller.value);
      if (inv != null) {
        vis = MatrixUtils.transformRect(inv, Offset.zero & viewport).shift(origin).inflate(48 / math.max(scale, 0.35));
      }
    }
    canvas.translate(-origin.dx, -origin.dy);
    final dim = lit != null;
    bool on(int i) => !dim || lit!.contains(i);

    // edges: when zoomed out only the stronger ones
    final minWeight = scale < 0.3 ? 0.75 : (scale < 0.6 ? 0.6 : 0.0);
    final edgePaint = Paint()..style = PaintingStyle.stroke;
    for (final e in filtered.edges) {
      if (e.kind == GraphEdgeKind.similar && e.weight < minWeight) continue;
      final a = graph.nodes[e.a], b = graph.nodes[e.b];
      if (vis != null && (math.max(a.x, b.x) < vis.left || math.min(a.x, b.x) > vis.right || math.max(a.y, b.y) < vis.top || math.min(a.y, b.y) > vis.bottom)) continue;
      final active = on(e.a) && on(e.b);
      final touches = selected != null && (e.a == selected || e.b == selected);
      var color = switch (e.kind) {
        GraphEdgeKind.link => scheme.primary,
        GraphEdgeKind.cites => scheme.tertiary,
        GraphEdgeKind.user => scheme.primary,
        GraphEdgeKind.contradicts => scheme.error,
        GraphEdgeKind.similar => scheme.onSurface.withValues(alpha: 0.10 + 0.30 * e.weight),
        _ => scheme.onSurface.withValues(alpha: 0.10),
      };
      if (!active) color = color.withValues(alpha: color.a * 0.15);
      if (touches && e.kind != GraphEdgeKind.contradicts) color = scheme.primary;
      edgePaint
        ..color = color
        ..strokeWidth = (e.kind == GraphEdgeKind.contradicts ? 3.0 : e.kind == GraphEdgeKind.link || e.kind == GraphEdgeKind.cites || e.kind == GraphEdgeKind.user || touches ? 2.2 : 1.0 + e.weight) / math.max(scale, 0.5);
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), edgePaint);
    }

    final fill = Paint();
    for (var i = 0; i < graph.nodes.length; i++) {
      if (!filtered.shows(i)) continue;
      final n = graph.nodes[i];
      final r = 5.0 * n.size;
      final pad = r + 6 / math.max(scale, 0.5);
      if (vis != null && (n.x + pad < vis.left || n.x - pad > vis.right || n.y + pad < vis.top || n.y - pad > vis.bottom)) continue;
      final base = tint?[n.cluster] ?? graphClusterColor(n.cluster, brightness);
      fill.color = on(i) && !(faded?.contains(n.cluster) ?? false) ? base : base.withValues(alpha: 0.18);
      final p = Offset(n.x, n.y);
      if (n.kind == GraphNodeKind.topic) {
        canvas.drawCircle(p, r, fill);
        canvas.drawCircle(
          p,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / math.max(scale, 0.5)
            ..color = scheme.surface,
        );
      } else if (n.kind == GraphNodeKind.note && graph.mode == 'facts') {
        canvas.drawRect(Rect.fromCenter(center: p, width: r * 1.6, height: r * 1.6), fill);
      } else {
        canvas.drawCircle(p, r, fill);
      }
      final ring = (added?.contains(i) ?? false) ? (brightness == Brightness.dark ? const Color(0xFF5BD68A) : const Color(0xFF1E8E4E)) : ((changed?.contains(i) ?? false) ? (brightness == Brightness.dark ? const Color(0xFFFFC53D) : const Color(0xFFC47F00)) : null);
      if (ring != null) {
        canvas.drawCircle(
          p,
          r + 3 / math.max(scale, 0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5 / math.max(scale, 0.5)
            ..color = on(i) ? ring : ring.withValues(alpha: 0.3),
        );
      }
      if (n.pinned) {
        // a pin: a short stem up and to the right of the dot with a round head
        final k = 1 / math.max(scale, 0.5);
        final head = p + Offset(r * 0.7 + 7 * k, -r * 0.7 - 7 * k);
        final pin = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * k
          ..strokeCap = StrokeCap.round
          ..color = on(i) ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.25);
        canvas.drawLine(p + Offset(r * 0.7, -r * 0.7), head, pin);
        canvas.drawCircle(head, 3.2 * k, Paint()..color = on(i) ? scheme.error : scheme.error.withValues(alpha: 0.25));
      }
      if (i == selected || (linkFrom != null && n.id == linkFrom)) {
        canvas.drawCircle(
          p,
          r + 4 / math.max(scale, 0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5 / math.max(scale, 0.5)
            ..color = scheme.onSurface,
        );
      }
    }

    if (line case final l?) {
      canvas.drawLine(
        l.from,
        l.to,
        Paint()
          ..color = scheme.primary
          ..strokeWidth = 2.2 / math.max(scale, 0.5),
      );
    }

    // labels at a size that does not change with the zoom; few when far away
    final fontSize = 12 / math.max(scale, 0.35);
    final cachedSize = fontSize > 18 ? 24.0 : 12.0;
    final textScale = fontSize / cachedSize;
    final labelled = <Rect>[];
    void label(int i, {bool bold = false, bool force = false}) {
      final n = graph.nodes[i];
      if (n.label.isEmpty) return;
      final lx = n.x + 5.0 * n.size + 2;
      if (vis != null && (lx + fontSize * 14 < vis.left || lx > vis.right || n.y + fontSize * 2 < vis.top || n.y - fontSize * 2 > vis.bottom)) return;
      final tp = _label(n.label, cachedSize, on(i) ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.25), bold: bold);
      final w = tp.width * textScale;
      final h = tp.height * textScale;
      final at = Offset(lx, n.y - h / 2);
      final rect = Rect.fromLTWH(at.dx, at.dy, w, h).inflate(2);
      if (vis != null && !vis.overlaps(rect)) return;
      if (!force && labelled.any(rect.overlaps)) return;
      labelled.add(rect);
      if (textScale == 1.0) {
        tp.paint(canvas, at);
      } else {
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.scale(textScale, textScale);
        tp.paint(canvas, Offset.zero);
        canvas.restore();
      }
    }

    final byImportance = _importance[graph] ??= ([for (var i = 0; i < graph.nodes.length; i++) i]..sort((a, b) => graph.nodes[b].size.compareTo(graph.nodes[a].size)));
    for (final i in byImportance) {
      final n = graph.nodes[i];
      final show = n.kind == GraphNodeKind.topic ? scale > 0.2 : (graph.mode == 'notes' ? scale > 0.35 : scale > 0.9);
      if (show && filtered.shows(i) && on(i) && i != selected) label(i, bold: n.kind == GraphNodeKind.topic);
    }
    if (selected != null) label(selected!, bold: true, force: true);
  }

  @override
  bool shouldRepaint(covariant GraphPainter old) => old.graph != graph || old.viewport != viewport || !identical(old.labels, labels) || !_sameSet(old.added, added) || !_sameSet(old.changed, changed) || old.filtered != filtered || old.selected != selected || old.lit != lit || old.brightness != brightness || !identical(old.tint, tint) || !identical(old.faded, faded) || old.moves != moves || old.line != line || old.linkFrom != linkFrom;
}

/// Uniform 2D spatial grid indexing [KnowledgeGraph.nodes] by `(x, y)` for O(1) average hit-testing.
class GraphSpatialGrid {
  final double cellSize;
  final Map<int, List<int>> _cells = {};
  double _maxNodeRadius = 0.0;

  /// Largest visual node radius (`5.0 * n.size`) among all indexed nodes.
  double get maxNodeRadius => _maxNodeRadius;

  GraphSpatialGrid(KnowledgeGraph g, {this.cellSize = 64.0}) {
    for (var i = 0; i < g.nodes.length; i++) {
      final n = g.nodes[i];
      final r = 5.0 * n.size;
      if (r > _maxNodeRadius) _maxNodeRadius = r;
      if (!n.x.isFinite || !n.y.isFinite) continue;
      final cx = (n.x / cellSize).floor();
      final cy = (n.y / cellSize).floor();
      (_cells[_key(cx, cy)] ??= []).add(i);
    }
  }

  static const int _offset = 1 << 20;
  static const int _mask = 0x1FFFFF;
  static const int _shift = 1 << 21;

  static int _key(int cx, int cy) {
    final ux = (cx + _offset) & _mask;
    final uy = (cy + _offset) & _mask;
    return ux * _shift + uy;
  }

  /// Returns candidate node indices whose cells overlap `[x - radius, x + radius] x [y - radius, y + radius]`.
  List<int> query(double x, double y, double radius) {
    if (radius < 0 || _cells.isEmpty || !x.isFinite || !y.isFinite) return const [];
    if (radius.isInfinite) {
      return [for (final bucket in _cells.values) ...bucket];
    }
    final minCx = ((x - radius) / cellSize).floor();
    final maxCx = ((x + radius) / cellSize).floor();
    final minCy = ((y - radius) / cellSize).floor();
    final maxCy = ((y + radius) / cellSize).floor();
    final spanX = maxCx - minCx + 1;
    final spanY = maxCy - minCy + 1;
    if (spanX > 64 && spanY > 64 && spanX * spanY > _cells.length * 4) {
      return [for (final bucket in _cells.values) ...bucket];
    }
    final out = <int>[];
    for (var cx = minCx; cx <= maxCx; cx++) {
      for (var cy = minCy; cy <= maxCy; cy++) {
        final bucket = _cells[_key(cx, cy)];
        if (bucket != null) out.addAll(bucket);
      }
    }
    return out;
  }
}
