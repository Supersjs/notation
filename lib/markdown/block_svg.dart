import 'dart:typed_data';
import 'dart:ui' as ui;

import '../algebra/data_plot.dart';
import '../extensions/extension_service.dart' show BlockDrawing;
import 'data_plot_picture.dart';
import 'extension_block.dart' show BlockPainter, ExtensionBlocks;
import 'markdown_parser.dart';

/// A block an extension drew, as a picture for the exports (PDF, web page): [svg] is a complete SVG document of [width] x [height].
class BlockPicture {
  final String svg;
  final double width, height;
  /// What [svg] was written from, for the exports that draw it themselves (LaTeX), and it as a PNG for those that take no SVG (Word).
  final BlockDrawing? drawing;
  final Uint8List? png;
  const BlockPicture(this.svg, this.width, this.height, {this.drawing, this.png});
}

/// The key a block is looked up by in the pictures [renderBlockPictures] made.
String blockPictureKey(String language, String code) => '${language.toLowerCase()}\u0000$code';

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

String _hex(Object? v, String fallback) => v is String && RegExp(r'^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(v) ? v.substring(0, 7) : fallback;

String _n(num v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

/// What an extension drew (lines and texts), written as SVG in black on a transparent ground.
BlockPicture blockToSvg(BlockDrawing d) {
  final b = StringBuffer('<svg xmlns="http://www.w3.org/2000/svg" width="${_n(d.width)}" height="${_n(d.height)}" viewBox="0 0 ${_n(d.width)} ${_n(d.height)}">');
  for (final s in d.strokes) {
    final points = [for (final p in (s['points'] as List)) '${_n(p[0] as num)},${_n(p[1] as num)}'];
    if (points.length < 2) continue;
    final own = s['faint'] == true ? '#dddddd' : (s['accent'] == true ? '#2f5d9f' : '#000000');
    final fill = s['solid'] == true ? _hex(s['color'], own) : (s['fill'] == null ? 'none' : _hex(s['fill'], 'none'));
    final dash = s['dash'];
    final w = (s['width'] as num?)?.toDouble() ?? 1.5;
    b.write('<polyline points="${points.join(' ')}" fill="$fill" stroke="${_hex(s['color'], own)}" stroke-width="${_n(w)}" stroke-linecap="round" stroke-linejoin="round"'
        '${dash == 'dashed' ? ' stroke-dasharray="8 5"' : dash == 'dotted' ? ' stroke-dasharray="1.5 4"' : ''}/>');
  }
  for (final t in d.texts) {
    final size = (t['size'] as num?)?.toDouble() ?? 14;
    // (SVG puts the text on its baseline: the drawing puts its top at y)
    final anchor = t['anchor'] == null || t['anchor'] == 'start' ? '' : ' text-anchor="${t['anchor']}"';
    final at = t['up'] == true
        ? 'x="0" y="${_n(size * 0.85)}" transform="translate(${_n(t['x'] as num)} ${_n(t['y'] as num)}) rotate(-90)"'
        : 'x="${_n(t['x'] as num)}" y="${_n((t['y'] as num) + size * 0.85)}"';
    b.write('<text $at$anchor font-size="${_n(size)}" font-family="sans-serif" fill="${_hex(t['color'], '#000000')}">${_esc(t['text'] as String)}</text>');
  }
  b.write('</svg>');
  return BlockPicture(b.toString(), d.width, d.height, drawing: d);
}

/// The key the picture of block [b] is kept under: what a data plot shows hangs on where it is (the table above it).
String pictureKeyOf(MdBlock b) => isDataPlot(b) ? '$dataPlotLanguage\u0000@${b.start}' : blockPictureKey(b.lang, b.code);

/// [d] as a PNG, three pixels to a unit, black on white.
Future<Uint8List> blockToPng(BlockDrawing d) async {
  const scale = 3.0;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final size = ui.Size(d.width * scale, d.height * scale);
  canvas.drawRect(ui.Offset.zero & size, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  BlockPainter(d, scale, const ui.Color(0xFF000000), accent: const ui.Color(0xFF2F5D9F)).paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.ceil(), size.height.ceil());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// Asks the extensions to draw every block of [text] they handle (once for the same block); a block that fails is left out, and stays
/// code in the export. The data plots are drawn here too, with a PNG of each when [png] is set. [width] is the width of the text on
/// the page.
Future<Map<String, BlockPicture>> renderBlockPictures(String text, {double width = 600, bool png = false}) async {
  final draw = ExtensionBlocks.draw;
  final out = <String, BlockPicture>{};
  final blocks = parseMarkdown(text);
  for (final b in blocks) {
    if (isDataPlot(b)) {
      final drawing = dataPlotAt(b.code, text, blocks, b.start, width).drawing;
      if (drawing == null) continue;
      final svg = blockToSvg(drawing);
      out[pictureKeyOf(b)] = BlockPicture(svg.svg, svg.width, svg.height, drawing: drawing, png: png ? await blockToPng(drawing) : null);
      continue;
    }
    if (draw == null || b.type != MdBlockType.code || !ExtensionBlocks.handles(b.lang)) continue;
    final key = blockPictureKey(b.lang, b.code);
    if (out.containsKey(key)) continue;
    try {
      out[key] = blockToSvg(await draw(b.lang.toLowerCase(), b.code, width));
    } catch (_) {}
  }
  return out;
}
