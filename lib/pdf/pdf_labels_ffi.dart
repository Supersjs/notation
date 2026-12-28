import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart' show Pdfrx, PdfrxEntryFunctions;

/// On pdfrx's isolate, the only one PDFium may be called from (see pdf_content_editor_ffi.dart).
List<String> _labels((Uint8List, String?) call) {
  final (bytes, module) = call;
  final p = getPdfium(modulePath: module);
  final buffer = malloc<ffi.Uint8>(bytes.length);
  buffer.asTypedList(bytes.length).setAll(0, bytes);
  try {
    final doc = p.FPDF_LoadMemDocument(buffer.cast(), bytes.length, ffi.nullptr);
    if (doc.address == 0) return const [];
    try {
      return [
        for (var i = 0; i < p.FPDF_GetPageCount(doc); i++)
          () {
            final length = p.FPDF_GetPageLabel(doc, i, ffi.nullptr, 0);
            if (length <= 2) return '';
            final out = malloc<ffi.Uint8>(length);
            try {
              p.FPDF_GetPageLabel(doc, i, out.cast(), length);
              // (UTF-16, with a zero at the end)
              final data = out.asTypedList(length - 2);
              return String.fromCharCodes([for (var j = 0; j + 1 < data.length; j += 2) data[j] | data[j + 1] << 8]);
            } finally {
              malloc.free(out);
            }
          }(),
      ];
    } finally {
      p.FPDF_CloseDocument(doc);
    }
  } finally {
    malloc.free(buffer);
  }
}

/// The label of each page of the PDF at [path]; null when the file cannot be read.
Future<List<String>?> readPageLabels(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    return await PdfrxEntryFunctions.instance.compute(_labels, (bytes, Pdfrx.pdfiumModulePath));
  } catch (e) {
    debugPrint('reading the page labels of a PDF failed: $e');
    return null;
  }
}

