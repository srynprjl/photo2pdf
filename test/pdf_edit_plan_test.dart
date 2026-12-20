import 'package:flutter_test/flutter_test.dart';
import 'package:photo2pdf/src/core/pdf_edit_plan.dart';

EditedPageRef _ref(int documentId, int pageNumber) =>
    EditedPageRef(documentId: documentId, pageNumber: pageNumber);

void main() {
  final List<EditedPageRef> merged = <EditedPageRef>[
    _ref(0, 1),
    _ref(0, 2),
    _ref(0, 3),
    _ref(1, 1),
    _ref(1, 2),
  ];

  test('keeping pages trims the list and keeps the order', () {
    final List<EditedPageRef> kept = keepEditedPages(merged, <int>[1, 3, 4]);
    expect(
      kept.map((EditedPageRef p) => '${p.documentId}:${p.pageNumber}'),
      <String>['0:1', '0:3', '1:1'],
    );
  });

  test('keeping an empty set leaves nothing', () {
    expect(keepEditedPages(merged, const <int>[]), isEmpty);
  });

  test('moving a page changes only its place', () {
    final List<EditedPageRef> moved = moveEditedPage(merged, 0, 3);
    expect(
      moved.map((EditedPageRef p) => '${p.documentId}:${p.pageNumber}'),
      <String>['0:2', '0:3', '1:1', '0:1', '1:2'],
    );
  });

  test('moving back to the end and out of range is safe', () {
    final List<EditedPageRef> moved = moveEditedPage(merged, 4, 0);
    expect(moved.first.pageNumber, 2);
    expect(moved.first.documentId, 1);
    expect(moveEditedPage(merged, 9, 0), merged);
    expect(moveEditedPage(merged, 0, 99).last.documentId, 0);
  });
}
