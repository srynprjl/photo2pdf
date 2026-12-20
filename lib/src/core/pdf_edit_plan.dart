/// The part of a page to keep, as fractions from 0 to 1 of the page as it is
/// shown after rotation. Left and top are the top-left corner.
class CropRect {
  const CropRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// The whole page: no crop.
  static const CropRect full = CropRect(left: 0, top: 0, right: 1, bottom: 1);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get widthFraction => right - left;
  double get heightFraction => bottom - top;

  bool get isFull =>
      left <= 0.0005 && top <= 0.0005 && right >= 0.9995 && bottom >= 0.9995;

  /// The same crop after the page turns a quarter turn clockwise.
  ///
  /// A point at `(x, y)` of the old page lands at `(1 - y, x)` of the new one,
  /// so the kept part turns with the picture.
  CropRect rotatedClockwise() {
    if (isFull) {
      return full;
    }
    return CropRect(left: 1 - bottom, top: left, right: 1 - top, bottom: right);
  }

  @override
  bool operator ==(Object other) =>
      other is CropRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// One page in the edited PDF: which source document it came from, which page
/// in that document, and how it is turned and cropped.
///
/// The order of the list these sit in is the order the pages will have in the
/// saved PDF, so merging, trimming and rearranging are all just list edits.
class EditedPageRef {
  const EditedPageRef({
    required this.documentId,
    required this.pageNumber,
    this.quarterTurns = 0,
    this.crop = CropRect.full,
  });

  /// Index into the list of open source documents.
  final int documentId;

  /// 1-based page number in that document.
  final int pageNumber;

  /// Clockwise quarter turns, 0 to 3, applied to the page on top of its own
  /// rotation.
  final int quarterTurns;

  /// The part of the turned page that goes into the saved PDF.
  final CropRect crop;

  bool get isTurned => (quarterTurns % 4) != 0;

  bool get isEdited => isTurned || !crop.isFull;

  EditedPageRef copyWith({int? quarterTurns, CropRect? crop}) {
    return EditedPageRef(
      documentId: documentId,
      pageNumber: pageNumber,
      quarterTurns: quarterTurns ?? this.quarterTurns,
      crop: crop ?? this.crop,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EditedPageRef &&
      other.documentId == documentId &&
      other.pageNumber == pageNumber &&
      other.quarterTurns == quarterTurns &&
      other.crop == crop;

  @override
  int get hashCode => Object.hash(documentId, pageNumber, quarterTurns, crop);
}

/// Keeps only the pages at the given 1-based positions, in their current
/// order. Positions outside the list are ignored.
List<EditedPageRef> keepEditedPages(
  List<EditedPageRef> pages,
  Iterable<int> keepOneBased,
) {
  final Set<int> keep = keepOneBased.toSet();
  final List<EditedPageRef> result = <EditedPageRef>[];
  for (int i = 0; i < pages.length; i++) {
    if (keep.contains(i + 1)) {
      result.add(pages[i]);
    }
  }
  return result;
}

/// Moves the page at [oldIndex] to [newIndex], returning a new list. The
/// indexes are the adjusted pair a reorderable list hands over: [newIndex] is
/// the position in the list after the page is taken out.
List<EditedPageRef> moveEditedPage(
  List<EditedPageRef> pages,
  int oldIndex,
  int newIndex,
) {
  if (oldIndex < 0 || oldIndex >= pages.length) {
    return List<EditedPageRef>.of(pages);
  }
  final List<EditedPageRef> result = List<EditedPageRef>.of(pages);
  final EditedPageRef moved = result.removeAt(oldIndex);
  result.insert(newIndex.clamp(0, result.length), moved);
  return result;
}
