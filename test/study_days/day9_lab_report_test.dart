import 'package:flutter_test/flutter_test.dart';
import 'package:notes/algebra/data_plot.dart';
import 'package:notes/algebra/fit.dart';
import 'package:notes/core/data_plot_blocks.dart';
import 'package:notes/markdown/block_svg.dart';
import 'package:notes/markdown/data_plot_dialog.dart';
import 'package:notes/markdown/document_export.dart';
import 'package:notes/markdown/latex_export.dart';
import 'package:notes/markdown/markdown_parser.dart';

/// Day 9, from the table measured in the lab to the report: a figure with a fitted line is put under the table, its result is a sentence
/// with its errors, a changed value changes the result, and the report that is exported draws the figure instead of its source.
const _table = '| L (m) | 0.20 | 0.40 | 0.60 | 0.80 | 1.00 |\n'
    '| --- | --- | --- | --- | --- | --- |\n'
    '| T² (s²) | 0.81 ± 0.12 | 1.60 ± 0.12 | 2.43 ± 0.12 | 3.20 ± 0.12 | 4.04 ± 0.12 |';

void main() {
  testWidgets('Day 9: table, figure, fit, report', (tester) async {
    const notes = '# Pendulum\n\n$_table';

    // 1. The figure goes under the table, with a caption of its own
    const plot = DataPlot(x: 'L (m)', y: 'T² (s²)', byRows: true, fit: FitKind.line);
    final report = insertDataPlot(const TextEditingValue(text: notes), notes.length, plot, 'Squared period against length.').text;
    final blocks = parseMarkdown(report);
    final at = blocks.firstWhere(isDataPlot);
    final read = DataPlot.parse(at.code)!;

    // 2. The fit is a sentence with its errors
    String? sentence(String text) {
      final b = parseMarkdown(text);
      final block = b.firstWhere(isDataPlot);
      return fitSentence(read, readPlot(read, tableFor(read, text, b, block.start)!));
    }

    expect(sentence(report), allOf(contains('4.03 ± 0.19'), contains('s²/m')));
    expect(sentence(report.replaceFirst('4.04', '5.04')), isNot(sentence(report)), reason: 'step 2: a corrected value changes the result');

    // 3. The exported report draws the figure; its source is nowhere read as text
    expect(withoutDataPlots(report), isNot(contains('dataplot')));
    await tester.runAsync(() async {
      final pictures = await renderBlockPictures(report, png: true);
      expect(pictures.values, hasLength(1));
      final html = documentHtml(report, const [], blockPictures: pictures);
      expect(html, contains('<svg'));
      expect(html, contains('Squared period against length.'));
      final tex = documentLatex(report, const [], blockPictures: pictures).tex;
      expect(tex, contains(r'\begin{tikzpicture}'));
      expect(tex, isNot(contains('dataplot')));
    });
  });
}
