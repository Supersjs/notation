/// A [DataPlot] drawn as lines and texts ([BlockDrawing]): for the screen and for every export.
library;

import 'dart:math' as math;

import '../algebra/data_plot.dart';
import '../algebra/fit.dart';
import '../algebra/plot.dart' show niceStep;
import '../extensions/extension_service.dart' show BlockDrawing;
import '../l10n/language.dart';
import 'markdown_parser.dart';
import 'table_formulas.dart';

/// Why there is no fit, in words.
String fitFailureText(FitFailure f) => switch (f) {
      FitFailure.tooFewPoints => tr('No fit: there are too few points.'),
      FitFailure.sameX => tr('No fit: the values across do not differ enough.'),
      FitFailure.needsPositiveX => tr('No fit: a power law needs values above zero across.'),
      FitFailure.needsOneSign => tr('No fit: the values up need one sign.'),
      FitFailure.noConvergence => tr('No fit: no best curve was found.'),
      FitFailure.overflow => tr('No fit: the numbers are too large.'),
    };

/// The figure of the block [code] at [at] in [text], or the sentence that says why there is none.
({BlockDrawing? drawing, String? why, DataPlot? plot, PlotData? data}) dataPlotAt(String code, String text, List<MdBlock> blocks, int at, double width) {
  final plot = DataPlot.parse(code);
  if (plot == null) return (drawing: null, why: tr('This figure does not say what to plot.'), plot: null, data: null);
  final rows = tableFor(plot, text, blocks, at);
  if (rows == null) return (drawing: null, why: tr('There is no table with "{x}" and "{y}" here.', {'x': plot.x, 'y': plot.y}), plot: plot, data: null);
  final data = readPlot(plot, rows);
  if (data.points.isEmpty) return (drawing: null, why: tr('The table has no numbers to plot.'), plot: plot, data: data);
  return (drawing: drawDataPlot(plot, data, width), why: null, plot: plot, data: data);
}

/// An axis from [low] to [high] (of the values, or of their logarithms), and where its ticks are.
class _Axis {
  final bool log;
  late final double low, high;
  late final List<double> ticks;

  _Axis(List<double> values, {required this.log}) {
    final v = [for (final x in values) if (x.isFinite && (!log || x > 0)) log ? math.log(x) / math.ln10 : x];
    var a = v.reduce(math.min), b = v.reduce(math.max);
    if (b - a <= 1e-12 * math.max(a.abs(), b.abs())) (a, b) = (a - (log ? 0.5 : (a == 0 ? 1 : a.abs() * 0.5)), b + (log ? 0.5 : (b == 0 ? 1 : b.abs() * 0.5)));
    final pad = (b - a) * 0.05;
    if (log) {
      low = a - pad;
      high = b + pad;
      var t = [for (var e = low.ceil(); e <= high; e++) e.toDouble()];
      if (t.length < 2) {
        t = [
          for (var e = low.floor(); e <= high; e++)
            for (final m in [1, 2, 5])
              if (e + math.log(m) / math.ln10 >= low && e + math.log(m) / math.ln10 <= high) e + math.log(m) / math.ln10,
        ];
      }
      ticks = [for (var i = 0; i < t.length; i += math.max(1, (t.length / 8).ceil())) t[i]];
    } else {
      // (from zero when the values come near it)
      low = a >= 0 && a < (b - a) ? 0 : a - pad;
      high = b <= 0 && -b < (b - a) ? 0 : b + pad;
      final step = niceStep(high - low, target: 6);
      ticks = [for (var i = (low / step).ceil(); i * step <= high; i++) i * step];
    }
  }

  /// Where [value] is from 0 to 1.
  double at(double value) => ((log ? math.log(math.max(value, 1e-300)) / math.ln10 : value) - low) / (high - low);

  /// The value at [t] from 0 to 1.
  double value(double t) {
    final v = low + t * (high - low);
    return log ? math.pow(10, v).toDouble() : v;
  }

  String label(double tick) {
    final v = log ? math.pow(10, tick).toDouble() : tick;
    return formatCellNumber(double.parse(v.toStringAsPrecision(6)));
  }
}

BlockDrawing drawDataPlot(DataPlot plot, PlotData data, double width) {
  final w = width.clamp(220.0, 640.0).toDouble();
  final strokes = <Map<String, Object?>>[], texts = <Map<String, Object?>>[];
  final size = w < 360 ? 11.0 : 12.5;
  const left = 58.0, right = 14.0;
  const top = 8.0;
  final height = w * 0.55;
  final residuals = plot.residuals && data.fit != null;
  final low = residuals ? height * 0.3 : 0.0;

  void line(List<List<double>> points, {double width = 1.2, bool faint = false, bool accent = false, bool solid = false, String? dash}) =>
      strokes.add({'points': points, 'width': width, if (faint) 'faint': true, if (accent) 'accent': true, if (solid) 'solid': true, 'dash': ?dash});
  void write(String text, double x, double y, {String anchor = 'start', bool up = false, double? font}) =>
      texts.add({'text': text, 'x': x, 'y': y, 'size': font ?? size, 'anchor': anchor, if (up) 'up': true});

  final xs = _Axis([for (final p in data.points) ...[p.x - (p.xError ?? 0), p.x, p.x + (p.xError ?? 0)]], log: plot.logX);
  final ys = _Axis([for (final p in data.points) ...[p.y - (p.yError ?? 0), p.y, p.y + (p.yError ?? 0)]], log: plot.logY);
  double px(double x) => left + xs.at(x) * (w - left - right);
  double py(double y) => top + (1 - ys.at(y).clamp(-0.02, 1.02)) * height;

  void frame(double from, double to, _Axis axis, double Function(double) y) {
    for (final t in xs.ticks) {
      final x = px(xs.log ? math.pow(10, t).toDouble() : t);
      line([[x, from], [x, to]], width: 0.8, faint: true);
    }
    for (final t in axis.ticks) {
      final at = y(axis.log ? math.pow(10, t).toDouble() : t);
      line([[left, at], [w - right, at]], width: 0.8, faint: true);
      write(axis.label(t), left - 6, at - size * 0.6, anchor: 'end');
    }
    line([[left, from], [left, to], [w - right, to]], width: 1.4);
  }

  frame(top, top + height, ys, py);
  String axisLabel(String? own, String name, String unit) => own ?? (unit.isEmpty ? name : tr('{name} in {unit}', {'name': name, 'unit': unit}));
  write(axisLabel(plot.yLabel, data.yName, data.yUnit), 2, top + height / 2, anchor: 'middle', up: true);

  if (data.fit case final fit?) {
    var run = <List<double>>[];
    for (var i = 0; i <= 160; i++) {
      final x = xs.value(i / 160), y = fit.at(x);
      final t = y.isFinite && (!ys.log || y > 0) ? ys.at(y) : double.nan;
      if (t >= -0.02 && t <= 1.02) {
        run.add([px(x), py(y)]);
      } else {
        if (run.length > 1) line(run, width: 1.6, accent: true);
        run = [];
      }
    }
    if (run.length > 1) line(run, width: 1.6, accent: true);
  }
  if (plot.line) {
    final sorted = [...data.points]..sort((a, b) => a.x.compareTo(b.x));
    line([for (final p in sorted) [px(p.x), py(p.y)]], width: 1.4);
  }
  void dot(double x, double y) => line([for (var i = 0; i <= 10; i++) [x + 3 * math.cos(i * math.pi / 5), y + 3 * math.sin(i * math.pi / 5)]], width: 1, solid: true);
  for (final p in data.points) {
    final x = px(p.x), y = py(p.y);
    if (p.yError case final e? when e > 0) {
      final a = py(plot.logY && p.y - e <= 0 ? ys.value(0) : p.y - e), b = py(p.y + e);
      line([[x, a], [x, b]]);
      line([[x - 4, a], [x + 4, a]]);
      line([[x - 4, b], [x + 4, b]]);
    }
    if (p.xError case final e? when e > 0) {
      final a = px(plot.logX && p.x - e <= 0 ? xs.value(0) : p.x - e), b = px(p.x + e);
      line([[a, y], [b, y]]);
      line([[a, y - 4], [a, y + 4]]);
      line([[b, y - 4], [b, y + 4]]);
    }
    dot(x, y);
  }

  var y = top + height;
  if (residuals) {
    final fit = data.fit!;
    final from = y + 22, to = from + low;
    final axis = _Axis([
      for (var i = 0; i < data.points.length; i++) ...[fit.residuals[i] - (data.points[i].yError ?? 0), fit.residuals[i] + (data.points[i].yError ?? 0)],
      0,
    ], log: false);
    double ry(double v) => from + (1 - axis.at(v)) * low;
    frame(from, to, axis, ry);
    line([[left, ry(0)], [w - right, ry(0)]], accent: true);
    for (var i = 0; i < data.points.length; i++) {
      final x = px(data.points[i].x);
      if (data.points[i].yError case final e? when e > 0) line([[x, ry(fit.residuals[i] - e)], [x, ry(fit.residuals[i] + e)]]);
      dot(x, ry(fit.residuals[i]));
    }
    write(tr('Residuals'), left + 4, from - size * 1.4);
    y = to;
  }
  for (final t in xs.ticks) {
    write(xs.label(t), px(xs.log ? math.pow(10, t).toDouble() : t), y + 5, anchor: 'middle');
  }
  y += 5 + size * 1.5;
  write(axisLabel(plot.xLabel, data.xName, data.xUnit), left + (w - left - right) / 2, y, anchor: 'middle');
  y += size * 1.7;

  void under(String text) {
    write(text, left + (w - left - right) / 2, y, anchor: 'middle', font: size * 0.95);
    y += size * 1.4;
  }

  if (data.fit case final fit?) {
    under(fitEquation(data));
    under([if (fit.r2 != null) 'R² = ${fit.r2!.toStringAsFixed(4)}', if (fit.reducedChi2 != null) 'χ²/ν = ${formatCellNumber(double.parse(fit.reducedChi2!.toStringAsPrecision(3)))}'].join('   '));
  } else if (data.failure case final f?) {
    under(fitFailureText(f));
  }
  if (data.leftOut > 0) under(trCount(data.leftOut, '{n} point left out: not a number.', '{n} points left out: not numbers.'));
  return BlockDrawing(w, y + 4, strokes, texts);
}
