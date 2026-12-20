/// One page in the edited PDF: which source document it came from, and which
/// page in that document.
///
/// The order of the list these sit in is the order the pages will have in the
/// saved PDF, so merging, trimming and rearranging are all just list edits.
class EditedPageRef {
  const EditedPageRef({required this.documentId, required this.pageNumber});

  /// Index into the list of open source documents.
  final int documentId;

  /// 1-based page number in that document.
  final int pageNumber;

  @override
  bool operator ==(Object other) =>
      other is EditedPageRef &&
      other.documentId == documentId &&
      other.pageNumber == pageNumber;

  @override
  int get hashCode => Object.hash(documentId, pageNumber);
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
