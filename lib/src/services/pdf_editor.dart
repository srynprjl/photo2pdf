import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../core/pdf_edit_plan.dart';
import 'page_encoder.dart';

/// Writes a new PDF from chosen pages of one or more open PDFs, in the order
/// given, with each page turned and cropped as asked.
///
/// A turned page keeps its text and pictures as vectors. A cropped page is
/// drawn at print quality and placed on a page the size of the kept part,
/// because a crop has to cut the page content, not only its paper.
///
/// The caller keeps the source documents open until this returns; they are
/// not disposed here.
class PdfEditor {
  PdfEditor._();

  /// Resolution a cropped page is drawn at, in dots per inch.
  static const double _cropDpi = 200;

  /// Longest side of a cropped page in pixels, so a huge sheet cannot run the
  /// app out of memory.
  static const double _maxCropPixels = 4096;

  static Future<Uint8List> build({
    required List<PdfDocument> documents,
    required List<EditedPageRef> pages,
    void Function(int done, int total)? onProgress,
  }) async {
    if (pages.isEmpty) {
      throw ArgumentError.value(pages, 'pages', 'cannot be empty');
    }
    final List<PdfDocument> temporary = <PdfDocument>[];
    PdfDocument? output;
    try {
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
        PdfPage page = sourcePages[ref.pageNumber - 1];
        final int turns = ref.quarterTurns % 4;
        if (turns != 0) {
          page = page.rotatedBy(PdfPageRotation.values[turns]);
        }
        if (!ref.crop.isFull) {
          final Uint8List? jpeg = await _renderCrop(page, ref.crop);
          if (jpeg != null) {
            final double widthPt = math.max(
              0.1,
              page.width * ref.crop.widthFraction,
            );
            final double heightPt = math.max(
              0.1,
              page.height * ref.crop.heightFraction,
            );
            final PdfDocument cropped = await PdfDocument.createFromJpegData(
              jpeg,
              width: widthPt,
              height: heightPt,
              sourceName:
                  'photo2pdf_crop_'
                  '${DateTime.now().microsecondsSinceEpoch}_${chosen.length}.pdf',
            );
            temporary.add(cropped);
            page = cropped.pages.first;
          }
        }
        chosen.add(page);
        onProgress?.call(chosen.length, total);
      }
      if (chosen.isEmpty) {
        throw const PdfException('No pages to save.');
      }

      output = await PdfDocument.createNew(
        sourceName:
            'photo2pdf_edit_${DateTime.now().microsecondsSinceEpoch}.pdf',
      );
      output.pages = chosen;
      final Uint8List bytes = await output.encodePdf();
      onProgress?.call(total, total);
      return bytes;
    } finally {
      await output?.dispose();
      for (final PdfDocument doc in temporary) {
        await doc.dispose();
      }
    }
  }

  /// Draws the kept part of [page] as a JPEG.
  static Future<Uint8List?> _renderCrop(PdfPage page, CropRect crop) async {
    if (page.width <= 0 || page.height <= 0) {
      return null;
    }
    double fullWidth = page.width / 72 * _cropDpi;
    double fullHeight = page.height / 72 * _cropDpi;
    final double longest = math.max(fullWidth, fullHeight);
    if (longest > _maxCropPixels) {
      final double shrink = _maxCropPixels / longest;
      fullWidth *= shrink;
      fullHeight *= shrink;
    }
    final int fullW = math.max(1, fullWidth.round());
    final int fullH = math.max(1, fullHeight.round());

    final double left = crop.left.clamp(0.0, 1.0);
    final double top = crop.top.clamp(0.0, 1.0);
    final double right = crop.right.clamp(0.0, 1.0);
    final double bottom = crop.bottom.clamp(0.0, 1.0);
    if (right - left <= 0 || bottom - top <= 0) {
      return null;
    }

    final int x = (left * fullW).round().clamp(0, fullW - 1);
    final int y = (top * fullH).round().clamp(0, fullH - 1);
    final int width = ((right - left) * fullW).round().clamp(1, fullW - x);
    final int height = ((bottom - top) * fullH).round().clamp(1, fullH - y);

    final PdfImage? raster = await page.render(
      x: x,
      y: y,
      width: width,
      height: height,
      fullWidth: fullW.toDouble(),
      fullHeight: fullH.toDouble(),
    );
    if (raster == null) {
      return null;
    }
    try {
      return await PageEncoder.encode(
        raster.pixels,
        width: raster.width,
        height: raster.height,
      );
    } finally {
      raster.dispose();
    }
  }
}
