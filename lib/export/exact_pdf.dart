/// Pictures of pages as a PDF of exactly the paper's size, to be printed at 100 %.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

/// Each of [pages] (PNG) on a page [widthPt] by [heightPt] points without any margin of its own.
Future<Uint8List> exactPagesPdf(List<Uint8List> pages, double widthPt, double heightPt) {
  final doc = pw.Document();
  for (final png in pages) {
    final image = pw.MemoryImage(png);
    doc.addPage(pw.Page(pageFormat: pdf.PdfPageFormat(widthPt, heightPt, marginAll: 0), margin: pw.EdgeInsets.zero, build: (_) => pw.Image(image, width: widthPt, height: heightPt, fit: pw.BoxFit.contain)));
  }
  return doc.save();
}
