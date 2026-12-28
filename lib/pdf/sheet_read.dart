/// Reads the lines of the pages of a PDF with where they stand, for [splitSheet].
library;

import 'package:pdfrx/pdfrx.dart';

import 'question_split.dart';

/// The lines of [page], as parts of its width and height from the left and the top. Empty for a page without text (a scan).
Future<List<SheetLine>> readSheetLines(PdfPage page) async {
  final loaded = await page.ensureLoaded();
  final text = await loaded.loadText();
  if (text == null) return const [];
  final full = text.fullText, rects = text.charRects, width = loaded.width, height = loaded.height;
  if (width <= 0 || height <= 0) return const [];
  final out = <SheetLine>[];
  var start = 0;
  double? left, top, right, bottom;
  void end(int at) {
    final words = full.substring(start, at).trim();
    if (words.isNotEmpty && left != null) {
      out.add(SheetLine(words, left: left! / width, top: top! / height, right: right! / width, bottom: bottom! / height));
    }
    left = top = right = bottom = null;
    start = at + 1;
  }

  for (var i = 0; i < full.length; i++) {
    if (full[i] == '\n') {
      end(i);
      continue;
    }
    if (i >= rects.length || full[i].trim().isEmpty) continue;
    // (turned as the page is shown, from its top left)
    final r = rects[i].toRect(page: loaded);
    if (left == null || r.left < left!) left = r.left;
    if (right == null || r.right > right!) right = r.right;
    if (top == null || r.top < top!) top = r.top;
    if (bottom == null || r.bottom > bottom!) bottom = r.bottom;
  }
  end(full.length);
  return out;
}
