import 'package:flutter/material.dart' hide Text;

import '../algebra/data_plot.dart';
import '../algebra/fit.dart';
import '../editor/rich_text_controller.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import 'data_plot_picture.dart' show fitFailureText;
import 'markdown_parser.dart';
import 'markdown_table.dart';
import 'table_formulas.dart';

/// What the settings of a figure were closed with.
typedef PlotChoice = ({DataPlot plot, String caption, bool useInText});

/// A first figure of the table [rows]: series in rows when the heads are down the first column, the first across and the second up,
/// with a straight line.
DataPlot firstPlot(List<List<String>> rows) {
  final byRows = rows.length >= 2 &&
      rows.first.length > 2 &&
      rows.every((r) => r.length > 1 && cellValue(r.first) == null) &&
      rows.first.skip(1).every((c) => cellValue(c) != null);
  final names = seriesNames(rows, byRows: byRows);
  return DataPlot(x: names.isEmpty ? '' : names.first, y: names.length > 1 ? names[1] : (names.isEmpty ? '' : names.first), byRows: byRows, fit: FitKind.line);
}

/// [v] with a figure of the table at [tableEnd] put after it, with a numbered caption that can be referred to.
TextEditingValue insertDataPlot(TextEditingValue v, int tableEnd, DataPlot plot, String caption) {
  var n = 1;
  while (v.text.contains('{#fig:plot-$n}')) {
    n++;
  }
  return insertBlock(v.copyWith(selection: TextSelection.collapsed(offset: tableEnd)), '${plot.block()}\n\nFigure: ${caption.replaceAll('\n', ' ')} {#fig:plot-$n}');
}

/// The sentence that says what the fit of [plot] gave, to be written into the report.
String? fitSentence(DataPlot plot, PlotData data) {
  if (data.fit == null) return null;
  if (data.fit!.kind != FitKind.line) return tr('The fit gives {equation}.', {'equation': fitEquation(data)});
  final slope = fitParameters(data).first;
  return tr('The slope of the fitted line is {value}.', {'value': '(${slope.value}) ${slope.unit}'.trim()});
}

String _parameterName(FitParameter p, int power) => switch (p) {
      FitParameter.slope => tr('Slope'),
      FitParameter.intercept => tr('Intercept'),
      FitParameter.coefficient => tr('Coefficient of x^{n}', {'n': power}),
      FitParameter.factor => tr('Factor'),
      FitParameter.rate => tr('Rate'),
      FitParameter.exponent => tr('Exponent'),
    };

/// The settings of a figure of the table [rows]: a sheet on a narrow screen, else a dialog. [caption] is asked for when the figure is
/// new; an existing one can write its result into the text instead.
Future<PlotChoice?> showDataPlotSettings(BuildContext context, List<List<String>> rows, DataPlot plot, {required bool isNew}) {
  final body = _PlotSettings(rows: rows, plot: plot, isNew: isNew);
  return MediaQuery.sizeOf(context).width < 600
      ? showModalBottomSheet<PlotChoice>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (context) => Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), child: body),
        )
      : showDialog<PlotChoice>(context: context, builder: (context) => Dialog(child: SizedBox(width: 420, child: Padding(padding: const EdgeInsets.all(20), child: body))));
}

class _PlotSettings extends StatefulWidget {
  final List<List<String>> rows;
  final DataPlot plot;
  final bool isNew;
  const _PlotSettings({required this.rows, required this.plot, required this.isNew});

  @override
  State<_PlotSettings> createState() => _PlotSettingsState();
}

class _PlotSettingsState extends State<_PlotSettings> {
  late bool _byRows = widget.plot.byRows, _line = widget.plot.line, _logX = widget.plot.logX, _logY = widget.plot.logY, _residuals = widget.plot.residuals;
  late String _x = widget.plot.x, _y = widget.plot.y;
  late String? _xError = widget.plot.xError, _yError = widget.plot.yError;
  late FitKind? _fit = widget.plot.fit;
  late int _degree = widget.plot.degree;
  late final _xLabel = TextEditingController(text: widget.plot.xLabel ?? '');
  late final _yLabel = TextEditingController(text: widget.plot.yLabel ?? '');
  final _caption = TextEditingController();

  @override
  void dispose() {
    _xLabel.dispose();
    _yLabel.dispose();
    _caption.dispose();
    super.dispose();
  }

  DataPlot get _plot => DataPlot(
        x: _x,
        y: _y,
        xError: _xError,
        yError: _yError,
        byRows: _byRows,
        line: _line,
        fit: _fit,
        degree: _degree,
        xLabel: _xLabel.text.trim().isEmpty ? null : _xLabel.text.trim(),
        yLabel: _yLabel.text.trim().isEmpty ? null : _yLabel.text.trim(),
        logX: _logX,
        logY: _logY,
        residuals: _residuals,
        other: widget.plot.other,
      );

  void _close(bool useInText) {
    final caption = _caption.text.trim().isEmpty ? tr('{y} against {x}.', {'y': splitHead(_y).$1, 'x': splitHead(_x).$1}) : _caption.text.trim();
    Navigator.pop(context, (plot: _plot, caption: caption, useInText: useInText));
  }

  Widget _choose<T>(String label, T value, List<(T, String)> items, ValueChanged<T> onChanged, {Key? key}) => InputDecorator(
        decoration: InputDecoration(labelText: label, isDense: true),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            key: key,
            value: value,
            isExpanded: true,
            isDense: true,
            items: [for (final (v, text) in items) DropdownMenuItem(value: v, child: Text.verbatim(text, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => onChanged(v as T)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final names = seriesNames(widget.rows, byRows: _byRows).toSet().where((n) => n.isNotEmpty).toList();
    if (!names.contains(_x) && names.isNotEmpty) _x = names.first;
    if (!names.contains(_y) && names.isNotEmpty) _y = names.length > 1 ? names[1] : names.first;
    if (!names.contains(_xError)) _xError = null;
    if (!names.contains(_yError)) _yError = null;
    final data = readPlot(_plot, widget.rows);
    final parameters = fitParameters(data);
    final series = [for (final n in names) (n, n)];
    final errors = [(null as String?, tr('From the ± in the cells')), for (final n in names) (n as String?, n)];
    final faint = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    const gap = SizedBox(height: 12);

    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(widget.isNew ? 'Plot this table' : 'Figure', style: Theme.of(context).textTheme.titleMedium),
        gap,
        _choose<bool>(tr('Series in'), _byRows, [(false, tr('Columns')), (true, tr('Rows'))], (v) => _byRows = v, key: const ValueKey('plot-series')),
        gap,
        _choose<String>(tr('Across'), _x, series, (v) => _x = v, key: const ValueKey('plot-x')),
        gap,
        _choose<String>(tr('Up'), _y, series, (v) => _y = v, key: const ValueKey('plot-y')),
        gap,
        _choose<String?>(tr('Error bars across'), _xError, errors, (v) => _xError = v),
        gap,
        _choose<String?>(tr('Error bars up'), _yError, errors, (v) => _yError = v),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Join the points'), value: _line, onChanged: (v) => setState(() => _line = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Logarithmic axis across'), value: _logX, onChanged: (v) => setState(() => _logX = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Logarithmic axis up'), value: _logY, onChanged: (v) => setState(() => _logY = v)),
        _choose<FitKind?>(tr('Fit'), _fit, [
          (null, tr('No fit')),
          (FitKind.line, tr('Straight line')),
          (FitKind.polynomial, tr('Polynomial')),
          (FitKind.exponential, tr('Exponential')),
          (FitKind.power, tr('Power law')),
        ], (v) => _fit = v, key: const ValueKey('plot-fit')),
        if (_fit == FitKind.polynomial) ...[
          gap,
          _choose<int>(tr('Degree'), _degree, [for (var d = 1; d <= maxFitDegree; d++) (d, '$d')], (v) => _degree = v),
        ],
        if (data.failure case final f?) ...[gap, Text.verbatim(fitFailureText(f), style: faint)],
        for (final p in parameters)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(child: Text.verbatim(_parameterName(p.what, p.power))),
              Text.verbatim('${p.value} ${p.unit}'.trim()),
            ]),
          ),
        if (data.fit case final fit?) ...[
          if (fit.r2 != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [const Expanded(child: Text.verbatim('R²')), Text.verbatim(fit.r2!.toStringAsFixed(4))])),
          gap,
          Text(
              fit.fromErrors
                  ? 'The errors of the points are taken as absolute, and as independent of each other.'
                  : data.points.any((p) => p.yError != null)
                      ? 'Not every point has an error above zero, so none is used: the uncertainties come from the scatter of the points.'
                      : 'No errors are given, so the uncertainties come from the scatter of the points.',
              style: faint),
          if (data.points.any((p) => (p.xError ?? 0) > 0)) Text('The errors across are drawn, but the fit does not use them.', style: faint),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show residuals'), value: _residuals, onChanged: (v) => setState(() => _residuals = v)),
        ],
        gap,
        TextField(controller: _xLabel, decoration: InputDecoration(labelText: tr('Label across'), hintText: _x, isDense: true)),
        gap,
        TextField(controller: _yLabel, decoration: InputDecoration(labelText: tr('Label up'), hintText: _y, isDense: true)),
        if (widget.isNew) ...[gap, TextField(controller: _caption, decoration: InputDecoration(labelText: tr('Caption'), isDense: true))],
        gap,
        Text('The figure follows the table: change a cell and it is drawn again.', style: faint),
        gap,
        OverflowBar(alignment: MainAxisAlignment.end, spacing: 8, children: [
          if (!widget.isNew && data.fit != null) TextButton(onPressed: () => _close(true), child: const Text('Use the result in the text')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('plot-done'), onPressed: names.isEmpty ? null : () => _close(false), child: Text(widget.isNew ? 'Add the figure' : 'Done')),
        ]),
      ]),
    );
  }
}

/// Opens the settings of the figure whose block starts at [at] of [c] and writes what was chosen.
Future<void> editDataPlot(BuildContext context, RichInlineTextController c, int at) async {
  List<MdBlock> blocks() => parseMarkdown(c.text);
  final found = blocks().where((b) => isDataPlot(b) && b.start == at).firstOrNull;
  if (found == null) return;
  final old = DataPlot.parse(found.code);
  // (a figure that does not say what to plot, or names nothing there is, is set up anew from the table above it)
  var rows = old == null ? null : tableFor(old, c.text, blocks(), at);
  if (rows == null) {
    final table = blocks().where((b) => b.type == MdBlockType.table && b.start < at).lastOrNull;
    rows = table == null ? null : parseTableText(c.text.substring(table.start, table.end));
  }
  if (rows == null) return;
  final was = c.text.substring(found.start, found.end);
  final choice = await showDataPlotSettings(context, rows, old ?? firstPlot(rows), isNew: false);
  if (choice == null || found.end > c.text.length || c.text.substring(found.start, found.end) != was) return;
  var block = choice.plot.block();
  if (choice.useInText) {
    final sentence = fitSentence(choice.plot, readPlot(choice.plot, rows));
    if (sentence != null) {
      // after the caption, when the figure has one
      final next = blocks().where((b) => b.start > found.end && (b.type != MdBlockType.paragraph || b.runs.isNotEmpty)).firstOrNull;
      final end = next != null && next.type == MdBlockType.caption ? next.end : found.end;
      c.replaceRanges([(start: found.start, end: found.end, text: block), (start: end, end: end, text: '\n\n$sentence')]);
      return;
    }
  }
  if (block != was) c.replaceRanges([(start: found.start, end: found.end, text: block)]);
}
