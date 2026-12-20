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

  test('a crop turns clockwise with its page', () {
    const CropRect crop = CropRect(
      left: 0.1,
      top: 0.2,
      right: 0.6,
      bottom: 0.9,
    );
    final CropRect turned = crop.rotatedClockwise();
    expect(turned.left, closeTo(0.1, 1e-9));
    expect(turned.top, closeTo(0.1, 1e-9));
    expect(turned.right, closeTo(0.8, 1e-9));
    expect(turned.bottom, closeTo(0.6, 1e-9));
    expect(CropRect.full.rotatedClockwise(), CropRect.full);
  });

  test('copyWith keeps the page and changes only what was asked', () {
    const EditedPageRef ref = EditedPageRef(documentId: 0, pageNumber: 2);
    final EditedPageRef next = ref.copyWith(
      quarterTurns: 1,
      crop: const CropRect(left: 0, top: 0, right: 0.5, bottom: 0.5),
    );
    expect(next.documentId, 0);
    expect(next.pageNumber, 2);
    expect(next.quarterTurns, 1);
    expect(next.isTurned, isTrue);
    expect(next.isEdited, isTrue);
    expect(ref.isEdited, isFalse);
  });

  test('moving back to the end and out of range is safe', () {
    final List<EditedPageRef> moved = moveEditedPage(merged, 4, 0);
    expect(moved.first.pageNumber, 2);
    expect(moved.first.documentId, 1);
    expect(moveEditedPage(merged, 9, 0), merged);
    expect(moveEditedPage(merged, 0, 99).last.documentId, 0);
  });
}
