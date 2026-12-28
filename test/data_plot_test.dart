import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes/algebra/data_plot.dart';
import 'package:notes/algebra/fit.dart';
import 'package:notes/block_editor/block_editor.dart';
import 'package:notes/core/data_plot_blocks.dart';
import 'package:notes/markdown/block_svg.dart';
import 'package:notes/markdown/data_plot_dialog.dart';
import 'package:notes/markdown/data_plot_view.dart';
import 'package:notes/markdown/document_export.dart';
import 'package:notes/markdown/latex_export.dart';
import 'package:notes/markdown/live_markdown.dart';
import 'package:notes/markdown/markdown_parser.dart';
import 'package:notes/review/study_material.dart';

const _table = '| L (m) | 0.20 | 0.40 | 0.60 | 0.80 | 1.00 |\n'
    '| --- | --- | --- | --- | --- | --- |\n'
    '| T² (s²) | 0.81 ± 0.12 | 1.60 ± 0.12 | 2.43 ± 0.12 | 3.20 ± 0.12 | 4.04 ± 0.12 |';

const _plot = '```dataplot\nx: L (m)\ny: T² (s²)\nseries: rows\nfit: line\nx-label: Length L in m\n```';

const _doc = '# Pendulum\n\n$_table\n\n$_plot\n\nFigure: Squared period against length. {#fig:plot-1}\n\nThe slope gives g, see {@fig:plot-1}.';

void main() {
  test('the block is read and written again as it was, unknown lines too', () {
    final plot = DataPlot.parse('x: a\ny: b\nfit: polynomial 3\nlog: x y\ndraw: line\nresiduals: yes\ncolour: red')!;
    expect((plot.fit, plot.degree, plot.logX, plot.logY, plot.line, plot.residuals), (FitKind.polynomial, 3, true, true, true, true));
    expect(DataPlot.parse(plot.write())!.write(), plot.write());
    expect(plot.write(), contains('colour: red'));
    expect(DataPlot.parse('x: a'), null);
    // to a version that does not know it, it is a block of code
    final block = parseMarkdown(_doc).where((b) => b.type == MdBlockType.code).single;
    expect(block.lang, 'dataplot');
    expect(DataPlot.parse(block.code)!.block(), _plot);
  });

  test('the table of the board: series in rows, errors from the cells', () {
    final blocks = parseMarkdown(_doc);
    final at = blocks.firstWhere(isDataPlot).start;
    final plot = DataPlot.parse(blocks.firstWhere(isDataPlot).code)!;
    final data = readPlot(plot, tableFor(plot, _doc, blocks, at)!);
    expect((data.points.length, data.leftOut, data.xName, data.xUnit, data.yName, data.yUnit), (5, 0, 'L', 'm', 'T²', 's²'));
    final slope = fitParameters(data).first;
    expect((slope.value, slope.unit), ('4.03 ± 0.19', 's²/m'));
    expect(fitParameters(data)[1].value, '0.00 ± 0.13');
    expect(fitSentence(plot, data), contains('(4.03 ± 0.19) s²/m'));
    expect(firstPlot(tableFor(plot, _doc, blocks, at)!).byRows, true);
  });

  test('cells that are not numbers are left out and counted', () {
    final rows = [
      ['x', 'y'],
      ['1', '2'],
      ['two', '4'],
      ['3', ''],
      ['', ''],
      ['-1', '5'],
      ['4', '=B2*4'],
    ];
    expect(readPlot(const DataPlot(x: 'x', y: 'y'), rows).leftOut, 2);
    final log = readPlot(const DataPlot(x: 'x', y: 'y', logX: true), rows);
    expect((log.points.length, log.leftOut), (2, 3));
    expect(log.points.last.y, 8);
  });

  test('the nearest table above with both heads is the one plotted', () {
    const text = '| x | y |\n| - | - |\n| 1 | 1 |\n\n| x | y |\n| - | - |\n| 2 | 2 |\n\n```dataplot\nx: x\ny: y\n```\n\n| x | y |\n| - | - |\n| 3 | 3 |';
    final blocks = parseMarkdown(text);
    final rows = tableFor(const DataPlot(x: 'x', y: 'y'), text, blocks, blocks.firstWhere(isDataPlot).start)!;
    expect(rows[1], ['2', '2']);
    expect(tableFor(const DataPlot(x: 'x', y: 'z'), text, blocks, 0), null);
  });

  test('a figure put under a table has a numbered caption of its own', () {
    final first = insertDataPlot(const TextEditingValue(text: '$_table\n\nafter'), _table.length, const DataPlot(x: 'L (m)', y: 'T² (s²)', byRows: true), 'One.');
    final second = insertDataPlot(first, _table.length, const DataPlot(x: 'L (m)', y: 'T² (s²)', byRows: true), 'Two.');
    final blocks = parseMarkdown(second.text);
    expect(blocks.where(isDataPlot).length, 2);
    expect(crossReferences(blocks), {'fig:plot-1': 'Figure 2', 'fig:plot-2': 'Figure 1'});
    expect(second.text, endsWith('after'));
  });

  test('what reads the note as prose does not get the block', () {
    final clean = withoutDataPlots(_doc);
    expect(clean.length, _doc.length);
    expect(clean, isNot(contains('dataplot')));
    expect(clean, isNot(contains('series: rows')));
    expect(clean, contains('Squared period against length.'));
    expect(textOfSection(_doc, 'Pendulum'), isNot(contains('x-label')));
  });

  test('a note with a figure makes the parts of a plan it would make without', () {
    final words = 'The period of a pendulum grows with the square root of its length. ' * 4;
    final with_ = '# Method\n\n$words\n\n# Results\n\n$words\n\n$_table\n\n$_plot';
    final without = '# Method\n\n$words\n\n# Results\n\n$words\n\n$_table';
    String parts(String text) => unitsFromText('n', text).map((u) => '${u.title} ${u.minutes}').join(', ');
    expect(parts(with_), parts(without));
    expect(unitsFromText('n', with_).map((u) => u.title), ['Method', 'Results']);
  });

  testWidgets('the exports draw it: SVG, TikZ and a picture in Word', (tester) async {
    await tester.runAsync(() async {
      final pictures = await renderBlockPictures(_doc, png: true);
      final picture = pictures.values.single;
      expect(picture.svg, contains('Length L in m'));
      expect(picture.png, isNotNull);
      final pages = DocumentPages(title: 'Pendulum', date: DateTime(2027));
      final html = documentHtml(_doc, const [], blockPictures: pictures);
      expect(html, contains('<svg'));
      expect(html, isNot(contains('series: rows')));
      final tex = documentLatex(_doc, const [], blockPictures: pictures).tex;
      expect(tex, contains(r'\begin{tikzpicture}'));
      expect(tex, contains(r'\usepackage{tikz}'));
      expect(tex, isNot(contains('series: rows')));
      final docx = documentDocx(_doc, const [], pages, blockPictures: pictures);
      expect(latin1.decode(docx), contains('word/media/image1.png'));
    });
  });

  testWidgets('it is drawn in the document, drawn again when the table changes, and undone with one stroke', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = LiveMarkdownController()..value = const TextEditingValue(text: '$_doc\n', selection: TextSelection.collapsed(offset: 0));
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: CustomScrollView(slivers: [SliverToBoxAdapter(child: BlockEditor(controller: c, focusNode: focus, style: documentTextStyle(16), width: 700))]))));
    focus.requestFocus();
    await tester.pump(const Duration(milliseconds: 600));
    DataPlotView view() => tester.widget<DataPlotView>(find.byType(DataPlotView));
    expect(find.byKey(const ValueKey('data-plot-settings')), findsOneWidget);
    expect(view().text, c.text);
    final at = c.text.indexOf('4.04');
    c.replaceRanges([(start: at, end: at + 4, text: '5.04')]);
    await tester.pumpAndSettle();
    expect(view().text, contains('5.04'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(c.text, '$_doc\n');
    expect(view().text, c.text);
  });
}
