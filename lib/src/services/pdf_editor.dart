import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../core/pdf_edit_plan.dart';

/// Writes a new PDF from chosen pages of one or more open PDFs, in the order
/// given.
///
/// The pages are copied by the PDF engine (PDFium), so text stays text and
/// images keep their quality. The caller keeps the source documents open until
/// this returns; they are not disposed here.
class PdfEditor {
  PdfEditor._();

  static Future<Uint8List> build({
    required List<PdfDocument> documents,
    required List<EditedPageRef> pages,
    void Function(int done, int total)? onProgress,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError.value(pages, 'pages', 'cannot be empty');
    }
    final List<PdfPage> chosen = <PdfPage>[];
    final int total = pages.length;
    onProgress?.call(0, total);

    for (final EditedPageRef ref in pages) {
      if (ref.documentId < 0 || ref.documentId >= documents.length) {
        continue;
      }
      final List<PdfPage> sourcePages = documents[ref.documentId].pages;
      if (ref.pageNumber < 1 || ref.pageNumber > sourcePages.length) {
        continue;
      }
      chosen.add(sourcePages[ref.pageNumber - 1]);
      onProgress?.call(chosen.length, total);
    }
    if (chosen.isEmpty) {
      throw const PdfException('No pages to save.');
    }

    final PdfDocument output = await PdfDocument.createNew(
      sourceName: 'photo2pdf_edit_${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    try {
      output.pages = chosen;
      final Uint8List bytes = await output.encodePdf();
      onProgress?.call(total, total);
      return bytes;
    } finally {
      await output.dispose();
    }
  }
}
