/// A figure drawn from a table of the document: what is plotted ([DataPlot]), and the numbers that go into it ([readPlot]).
///
/// It is written in the text as a block of code in the language `dataplot`, one `key: value` a line, so that an app that does not know
/// it keeps it and shows it as it is. It names the columns (or rows) by their heads; the table is the nearest one above (else below)
/// that has them, so the figure follows the table.
library;

import '../markdown/markdown_parser.dart';
import '../markdown/markdown_table.dart';
import '../markdown/table_formulas.dart';
import 'fit.dart';
import 'uncertain.dart';

const dataPlotLanguage = 'dataplot';

bool isDataPlot(MdBlock b) => b.type == MdBlockType.code && b.lang.toLowerCase() == dataPlotLanguage;

class DataPlot {
  /// The heads of what is plotted across and up, and of their errors (null: from the `±` in the cells).
  final String x, y;
  final String? xError, yError;

  /// The series are the rows of the table, their heads in the first column.
  final bool byRows;

  /// The points are joined by a line.
  final bool line;
  final FitKind? fit;

  /// Of a polynomial fit.
  final int degree;

  /// The labels of the axes when they are not the heads.
  final String? xLabel, yLabel;
  final bool logX, logY, residuals;

  /// Lines this version does not know (kept when the block is written again).
  final List<String> other;

  const DataPlot(
      {required this.x,
      required this.y,
      this.xError,
      this.yError,
      this.byRows = false,
      this.line = false,
      this.fit,
      this.degree = 2,
      this.xLabel,
      this.yLabel,
      this.logX = false,
      this.logY = false,
      this.residuals = false,
      this.other = const []});

  /// What the block [code] says, or null when it does not say what to plot.
  static DataPlot? parse(String code) {
    final values = <String, String>{};
    final other = <String>[];
    const known = {'x', 'y', 'x-errors', 'y-errors', 'series', 'draw', 'fit', 'x-label', 'y-label', 'log', 'residuals'};
    for (final line in code.split('\n')) {
      final at = line.indexOf(':');
      final key = at < 0 ? '' : line.substring(0, at).trim().toLowerCase();
      if (known.contains(key)) {
        values[key] = line.substring(at + 1).trim();
      } else if (line.trim().isNotEmpty) {
        other.add(line);
      }
    }
    String? get(String key) => (values[key] ?? '').isEmpty ? null : values[key];
    final x = get('x'), y = get('y');
    if (x == null || y == null) return null;
    final fit = (get('fit') ?? '').toLowerCase().split(RegExp(r'\s+'));
    final log = (get('log') ?? '').toLowerCase().split(RegExp(r'[\s,]+'));
    return DataPlot(
      x: x,
      y: y,
      xError: get('x-errors'),
      yError: get('y-errors'),
      byRows: get('series') == 'rows',
      line: get('draw') == 'line',
      fit: FitKind.values.where((k) => k.name == fit.first).firstOrNull,
      degree: fit.length > 1 ? (int.tryParse(fit[1]) ?? 2).clamp(1, maxFitDegree) : 2,
      xLabel: get('x-label'),
      yLabel: get('y-label'),
      logX: log.contains('x'),
      logY: log.contains('y'),
      residuals: get('residuals') == 'yes',
      other: other,
    );
  }

  /// The inside of the block.
  String write() => [
        'x: $x',
        'y: $y',
        if (byRows) 'series: rows',
        if (xError != null) 'x-errors: $xError',
        if (yError != null) 'y-errors: $yError',
        if (line) 'draw: line',
        if (fit != null) 'fit: ${fit!.name}${fit == FitKind.polynomial ? ' $degree' : ''}',
        if (xLabel != null) 'x-label: $xLabel',
        if (yLabel != null) 'y-label: $yLabel',
        if (logX || logY) 'log: ${[if (logX) 'x', if (logY) 'y'].join(' ')}',
        if (residuals) 'residuals: yes',
        ...other,
      ].join('\n');

  /// The whole block, fences and all.
  String block() => '```$dataPlotLanguage\n${write()}\n```';
}

/// The heads of the series of a table: of its columns, or of its rows.
List<String> seriesNames(List<List<String>> rows, {required bool byRows}) =>
    rows.isEmpty ? const [] : [for (final h in byRows ? [for (final r in rows) r.isEmpty ? '' : r.first] : rows.first) h.trim()];

/// The table the figure at [at] is drawn from: the nearest above it that has both heads, else the nearest below.
List<List<String>>? tableFor(DataPlot plot, String text, List<MdBlock> blocks, int at) {
  final tables = [for (final b in blocks) if (b.type == MdBlockType.table) b];
  for (final b in [...tables.where((b) => b.start < at).toList().reversed, ...tables.where((b) => b.start > at)]) {
    final rows = parseTableText(text.substring(b.start, b.end));
    if (rows == null) continue;
    final names = seriesNames(rows, byRows: plot.byRows);
    if (names.contains(plot.x) && names.contains(plot.y)) return rows;
  }
  return null;
}

/// `T² (s²)` as its name and unit.
(String, String) splitHead(String head) {
  final plain = head.replaceAll('**', '').replaceAll(r'$', '').replaceAll('`', '').trim();
  final m = RegExp(r'^(.*?)\s*(?:\(([^()]+)\)|\[([^\[\]]+)\])$').firstMatch(plain);
  if (m == null || m.group(1)!.isEmpty) return (plain, '');
  return (m.group(1)!, (m.group(2) ?? m.group(3))!.trim());
}

class PlotPoint {
  final double x, y;
  final double? xError, yError;
  const PlotPoint(this.x, this.y, {this.xError, this.yError});
}

/// What a figure shows, worked out from its table.
class PlotData {
  final List<PlotPoint> points;

  /// Rows (or columns) of the table with something in them that could not be plotted.
  final int leftOut;
  final String xName, yName, xUnit, yUnit;
  final FitResult? fit;
  final FitFailure? failure;

  const PlotData({required this.points, required this.leftOut, required this.xName, required this.yName, this.xUnit = '', this.yUnit = '', this.fit, this.failure});
}

/// The numbers of [plot] in [rows] (a table with its head). A fit uses the errors up, not those across.
PlotData readPlot(DataPlot plot, List<List<String>> rows) {
  final names = seriesNames(rows, byRows: plot.byRows);
  final sheet = TableSheet(rows);
  final count = plot.byRows ? rows.first.length - 1 : rows.length - 1;
  final xAt = names.indexOf(plot.x), yAt = names.indexOf(plot.y);
  final xErrorAt = plot.xError == null ? -1 : names.indexOf(plot.xError!), yErrorAt = plot.yError == null ? -1 : names.indexOf(plot.yError!);
  (int, int) cell(int series, int j) => plot.byRows ? (series, j + 1) : (j + 1, series);
  String text((int, int) at) => at.$1 < rows.length && at.$2 < rows[at.$1].length ? rows[at.$1][at.$2].trim() : '';
  Uncertain? number((int, int) at) => sheet.number(at.$1, at.$2);

  var (xName, xUnit) = splitHead(plot.x);
  var (yName, yUnit) = splitHead(plot.y);
  final points = <PlotPoint>[];
  var leftOut = 0;
  for (var j = 0; j < count && xAt >= 0 && yAt >= 0; j++) {
    final x = number(cell(xAt, j)), y = number(cell(yAt, j));
    if (text(cell(xAt, j)).isEmpty && text(cell(yAt, j)).isEmpty) continue;
    if (x == null || y == null || (plot.logX && x.value <= 0) || (plot.logY && y.value <= 0)) {
      leftOut++;
      continue;
    }
    if (xUnit.isEmpty) xUnit = parseMeasured(text(cell(xAt, j)))?.unit ?? '';
    if (yUnit.isEmpty) yUnit = parseMeasured(text(cell(yAt, j)))?.unit ?? '';
    double? errorOf(Uncertain v, int column) => column >= 0 ? number(cell(column, j))?.value.abs() : (v.isMeasured ? v.error : null);
    points.add(PlotPoint(x.value, y.value, xError: errorOf(x, xErrorAt), yError: errorOf(y, yErrorAt)));
  }
  final result = plot.fit == null
      ? null
      : fitPoints(plot.fit!, [for (final p in points) p.x], [for (final p in points) p.y], sigma: [for (final p in points) p.yError], degree: plot.degree);
  return PlotData(points: points, leftOut: leftOut, xName: xName, yName: yName, xUnit: xUnit, yUnit: yUnit, fit: result?.fit, failure: result?.failure);
}

/// The unit of [a] per [b].
String unitPer(String a, String b) {
  String bracket(String u) => RegExp(r'[\s/·*]').hasMatch(u) ? '($u)' : u;
  if (b.isEmpty) return a;
  return '${a.isEmpty ? '1' : a}/${bracket(b)}';
}

/// The fit's equation with its numbers, in the names of the table.
String fitEquation(PlotData data) {
  final fit = data.fit!;
  final x = data.xName, y = data.yName;
  String n(int i) => '(${writeUncertain(fit.values[i], fit.errors[i])})';
  String power(int k) => k == 0 ? '' : '·$x${k == 1 ? '' : '^$k'}';
  return switch (fit.kind) {
    FitKind.line => '$y = ${n(1)}·$x + ${n(0)}',
    FitKind.polynomial => '$y = ${[for (var k = fit.degree; k >= 0; k--) '${n(k)}${power(k)}'].join(' + ')}',
    FitKind.exponential => '$y = ${n(0)}·e^(${n(1)}·$x)',
    FitKind.power => '$y = ${n(0)}·$x^${n(1)}',
  };
}

/// What a parameter of a fit is.
enum FitParameter { slope, intercept, coefficient, factor, rate, exponent }

/// The parameters of a fit as they are written: what each is, its value with its error, and its unit.
List<({FitParameter what, int power, String value, String unit})> fitParameters(PlotData data) {
  final fit = data.fit;
  if (fit == null) return const [];
  ({FitParameter what, int power, String value, String unit}) of(FitParameter what, int i, String unit, [int power = 0]) =>
      (what: what, power: power, value: writeUncertain(fit.values[i], fit.errors[i]), unit: unit);
  var per = data.yUnit;
  return switch (fit.kind) {
    FitKind.line => [of(FitParameter.slope, 1, unitPer(data.yUnit, data.xUnit), 1), of(FitParameter.intercept, 0, data.yUnit)],
    FitKind.polynomial => [
        for (var k = 0; k <= fit.degree; k++, per = unitPer(per, data.xUnit)) of(FitParameter.coefficient, k, per, k),
      ],
    FitKind.exponential => [of(FitParameter.factor, 0, data.yUnit), of(FitParameter.rate, 1, unitPer('', data.xUnit))],
    // (the unit of a power law's factor hangs on the exponent: it is not written)
    FitKind.power => [of(FitParameter.factor, 0, ''), of(FitParameter.exponent, 1, '')],
  };
}
