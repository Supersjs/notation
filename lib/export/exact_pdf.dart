/// Pictures of pages as a PDF of exactly the paper's size, to be printed at 100 %.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import 'note_export_service.dart';

/// Each of [pages] (PNG) on a page [widthPt] by [heightPt] points without any margin of its own.
Future<Uint8List> exactPagesPdf(List<Uint8List> pages, double widthPt, double heightPt) {
  final doc = pw.Document();
  for (final png in pages) {
    final image = pw.MemoryImage(png);
    doc.addPage(pw.Page(pageFormat: pdf.PdfPageFormat(widthPt, heightPt, marginAll: 0), margin: pw.EdgeInsets.zero, build: (_) => pw.Image(image, width: widthPt, height: heightPt, fit: pw.BoxFit.contain)));
  }
  return doc.save();
}

/// The pages of the note [noteId] a sheet of [sides] sides prints, and whether something is drawn on a page after them (which is not
/// printed). Everything that is drawn counts, ink as well as text boxes, pictures and highlights, as when a note is exported.
Future<({List<int> pages, bool more})> writtenSides(NoteExportService service, String noteId, int sides) async {
  final scene = await service.scene(noteId);
  try {
    final drawn = scene.picturePages;
    return (pages: [for (final p in drawn) if (p < sides) p], more: drawn.any((p) => p >= sides));
  } finally {
    scene.dispose();
  }
}
