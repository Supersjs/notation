import 'package:flutter/material.dart' hide Text;

import '../l10n/text.dart';
import 'data_plot_picture.dart';
import 'extension_block.dart' show BlockPainter;
import 'markdown_parser.dart';

/// A data plot in the written document: drawn from the table of [text] it names, so it is drawn again when the table changes. [edit]
/// is the button that opens its settings (null: it cannot be changed here).
class DataPlotView extends StatelessWidget {
  final String code, text;
  final List<MdBlock> blocks;
  final int at;
  final double width, fontSize;
  final Color textColor;
  final Widget? edit;

  const DataPlotView({super.key, required this.code, required this.text, required this.blocks, required this.at, required this.width, required this.fontSize, required this.textColor, this.edit});

  @override
  Widget build(BuildContext context) {
    final figure = dataPlotAt(code, text, blocks, at, width);
    final drawing = figure.drawing;
    final pad = fontSize * 0.3;
    final scale = drawing == null ? 1.0 : (width / drawing.width).clamp(0.05, 1.0);
    final Widget shown = drawing == null
        ? Text.verbatim(figure.why!, style: TextStyle(fontSize: fontSize * 0.85, color: textColor.withValues(alpha: 0.6)))
        : CustomPaint(
            size: Size(drawing.width * scale, drawing.height * scale),
            painter: BlockPainter(drawing, scale, textColor, accent: Theme.of(context).colorScheme.primary),
          );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: pad),
      child: SizedBox(
        width: width,
        child: Stack(children: [
          SizedBox(width: width, child: Center(child: shown)),
          if (edit case final button?) PositionedDirectional(top: 0, end: 0, child: button),
        ]),
      ),
    );
  }
}
