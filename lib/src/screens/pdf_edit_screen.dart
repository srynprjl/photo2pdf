import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, TextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart'
    show
        PdfDocument,
        PdfImage,
        PdfPage,
        PdfPageRotation,
        PdfPageWithRotationExtension,
        PdfPasswordException;

import '../core/page_selection.dart';
import '../core/pdf_edit_plan.dart';
import '../core/platform_info.dart';
import '../services/file_opener.dart';
import '../services/page_encoder.dart';
import '../services/pdf_editor.dart';
import '../services/pdf_saver.dart';
import '../services/save_location.dart';
import '../services/settings_store.dart';
import '../widgets/notices.dart';

/// Merges, trims and rearranges PDF pages, then saves the result as one PDF.
///
/// Every page in the list is a reference to a page of one of the opened PDFs.
/// Adding a PDF appends its pages (merge), removing rows trims pages, and
/// dragging a row changes the order. All three work together on one list.
class PdfEditScreen extends StatefulWidget {
  const PdfEditScreen({super.key});

  @override
  State<PdfEditScreen> createState() => _PdfEditScreenState();
}

/// One opened PDF and the pages it contributed.
class _PdfSource {
  const _PdfSource({required this.name, required this.document});

  final String name;
  final PdfDocument document;
}

/// One row of the edited document: a stable id for the widget key, and the
/// page it points at.
class _EditPageItem {
  const _EditPageItem({required this.id, required this.ref});

  final int id;
  final EditedPageRef ref;
}

class _PdfEditScreenState extends State<PdfEditScreen> {
  final List<_PdfSource> _sources = <_PdfSource>[];
  final List<_EditPageItem> _items = <_EditPageItem>[];
  int _nextItemId = 0;

  /// True while the person picks several pages to remove together.
  bool _selecting = false;

  /// Row ids of the picked pages.
  final Set<int> _selectedIds = <int>{};

  bool _busy = false;

  /// True while the pages are turned into the new PDF.
  bool _saving = false;

  /// Pages done out of [_total] while saving; zero means work has no count.
  int _done = 0;
  int _total = 0;

  /// The name typed in the rename dialog, without `.pdf`. Null means the
  /// suggested name is used.
  String? _customName;

  SaveLocation _location = const SaveLocation();

  /// Thumbnails already asked for, keyed by source document and page.
  final Map<String, Future<Uint8List?>> _thumbs =
      <String, Future<Uint8List?>>{};

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _trimController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  /// How many passwords have been asked for in the current open, so a second
  /// try can say the first was wrong.
  int _passwordAttempts = 0;

  @override
  void initState() {
    super.initState();
    _loadLocation();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _trimController.dispose();
    _passwordController.dispose();
    for (final _PdfSource source in _sources) {
      unawaited(source.document.dispose());
    }
    super.dispose();
  }

  Future<void> _loadLocation() async {
    final SaveLocation location = await SettingsStore.instance
        .loadSaveLocation();
    if (!mounted) return;
    setState(() => _location = location);
  }

  Future<void> _addPdf() async {
    if (_busy) return;
    try {
      final List<PlatformFile> files = await FilePicker.pickFiles(
        dialogTitle: 'Choose PDFs',
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      if (files.isEmpty || !mounted) return;

      setState(() {
        _busy = true;
        _saving = false;
        _done = 0;
        _total = 0;
      });

      int addedPages = 0;
      int addedFiles = 0;
      for (final PlatformFile file in files) {
        if (!mounted) return;
        final Uint8List bytes = await file.readAsBytes();
        _passwordAttempts = 0;

        Future<String?> passwordProvider() async {
          final String? entered = await _askPassword(file.name);
          return entered;
        }

        PdfDocument? document;
        try {
          document = await PdfDocument.openData(
            bytes,
            sourceName: '${file.name}#${DateTime.now().microsecondsSinceEpoch}',
            passwordProvider: passwordProvider,
          );
        } on PdfPasswordException {
          _notify(
            '${file.name} is locked and needs its password to open.',
            isError: true,
          );
          continue;
        }
        if (!mounted) {
          unawaited(document.dispose());
          return;
        }

        final int pageCount = document.pages.length;
        if (pageCount == 0) {
          unawaited(document.dispose());
          _notify('${file.name} has no pages.', isError: true);
          continue;
        }

        final int documentId = _sources.length;
        final PdfDocument opened = document;
        setState(() {
          _sources.add(_PdfSource(name: file.name, document: opened));
          for (int page = 1; page <= pageCount; page++) {
            _items.add(
              _EditPageItem(
                id: _nextItemId++,
                ref: EditedPageRef(documentId: documentId, pageNumber: page),
              ),
            );
          }
        });
        addedPages += pageCount;
        addedFiles++;
      }

      if (addedFiles > 0 && mounted) {
        _notify(
          'Added $addedPages page${addedPages == 1 ? '' : 's'} '
          'from $addedFiles PDF${addedFiles == 1 ? '' : 's'}',
        );
      }
    } catch (error) {
      if (mounted) {
        _notify('Could not read the PDF: $error', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _done = 0;
          _total = 0;
        });
      }
    }
  }

  Future<String?> _askPassword(String fileName) async {
    final int attempt = _passwordAttempts++;
    _passwordController.clear();
    final String? entered = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: Text(attempt == 0 ? 'This PDF is locked' : 'Wrong password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordController,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Password',
                helperText: 'Asked once to open the document. Never saved.',
              ),
              onSubmitted: (String value) {
                if (value.isNotEmpty) {
                  Navigator.of(context).pop(value);
                }
              },
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (_passwordController.text.isNotEmpty) {
                Navigator.of(context).pop(_passwordController.text);
              }
            },
            child: const Text('Open'),
          ),
        ],
      ),
    );
    return entered;
  }

  /// The source page with the row's turns applied, ready to draw.
  PdfPage? _shownPage(EditedPageRef ref) {
    if (ref.documentId < 0 || ref.documentId >= _sources.length) {
      return null;
    }
    final List<PdfPage> pages = _sources[ref.documentId].document.pages;
    if (ref.pageNumber < 1 || ref.pageNumber > pages.length) {
      return null;
    }
    PdfPage page = pages[ref.pageNumber - 1];
    final int turns = ref.quarterTurns % 4;
    if (turns != 0) {
      page = page.rotatedBy(PdfPageRotation.values[turns]);
    }
    return page;
  }

  /// A thumbnail of the page as it will look: turned, and cropped when
  /// [applyCrop] is true. Cached per edit, so a row does not redraw when it is
  /// rebuilt.
  Future<Uint8List?> _thumbnail(EditedPageRef ref) {
    final CropRect crop = ref.crop;
    final String key =
        '${ref.documentId}:${ref.pageNumber}:${ref.quarterTurns}:'
        '${crop.left.toStringAsFixed(3)},${crop.top.toStringAsFixed(3)},'
        '${crop.right.toStringAsFixed(3)},${crop.bottom.toStringAsFixed(3)}';
    return _thumbs.putIfAbsent(
      key,
      () => _renderPage(ref, width: 120, applyCrop: true),
    );
  }

  Future<Uint8List?> _renderPage(
    EditedPageRef ref, {
    required double width,
    required bool applyCrop,
  }) async {
    final PdfPage? page = _shownPage(ref);
    if (page == null || page.width <= 0 || page.height <= 0) {
      return null;
    }
    final double fullWidth = width;
    final double fullHeight = width * page.height / page.width;
    final CropRect crop = applyCrop ? ref.crop : CropRect.full;
    try {
      final PdfImage? raster;
      if (crop.isFull) {
        raster = await page.render(
          fullWidth: fullWidth,
          fullHeight: fullHeight,
        );
      } else {
        final int fullW = math.max(1, fullWidth.round());
        final int fullH = math.max(1, fullHeight.round());
        final int x = (crop.left * fullW).round().clamp(0, fullW - 1);
        final int y = (crop.top * fullH).round().clamp(0, fullH - 1);
        final int w = ((crop.right - crop.left) * fullW).round().clamp(
          1,
          fullW - x,
        );
        final int h = ((crop.bottom - crop.top) * fullH).round().clamp(
          1,
          fullH - y,
        );
        raster = await page.render(
          x: x,
          y: y,
          width: w,
          height: h,
          fullWidth: fullW.toDouble(),
          fullHeight: fullH.toDouble(),
        );
      }
      if (raster == null) return null;
      try {
        return await PageEncoder.encode(
          raster.pixels,
          width: raster.width,
          height: raster.height,
        );
      } finally {
        raster.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  /// Turns one page a quarter turn clockwise. A crop turns with it, so the
  /// same part of the picture stays kept.
  void _rotateAt(int index) {
    if (_busy || index < 0 || index >= _items.length) return;
    final _EditPageItem item = _items[index];
    final EditedPageRef next = item.ref.copyWith(
      quarterTurns: (item.ref.quarterTurns + 1) % 4,
      crop: item.ref.crop.rotatedClockwise(),
    );
    setState(() => _items[index] = _EditPageItem(id: item.id, ref: next));
  }

  /// Opens the crop dialog for one page and stores the chosen part.
  Future<void> _cropAt(int index) async {
    if (_busy || index < 0 || index >= _items.length) return;
    final _EditPageItem item = _items[index];
    final EditedPageRef ref = item.ref;
    final PdfPage? shown = _shownPage(ref);
    if (shown == null || shown.width <= 0 || shown.height <= 0) return;
    final double aspect = shown.width / shown.height;
    final Uint8List? preview = await _renderPage(
      ref,
      width: 520,
      applyCrop: false,
    );
    if (!mounted) return;
    final CropRect? crop = await showDialog<CropRect>(
      context: context,
      builder: (BuildContext context) =>
          _CropDialog(preview: preview, aspectRatio: aspect, initial: ref.crop),
    );
    if (crop == null || !mounted) return;
    // The list may have changed while the dialog was open; find the row by id.
    final int at = _items.indexWhere(
      (_EditPageItem candidate) => candidate.id == item.id,
    );
    if (at < 0) return;
    setState(
      () => _items[at] = _EditPageItem(
        id: item.id,
        ref: ref.copyWith(crop: crop),
      ),
    );
  }

  /// ` · turned 90° · cropped`, or empty for an untouched page.
  static String _pageNote(EditedPageRef ref) {
    final List<String> parts = <String>[];
    if (ref.isTurned) {
      parts.add('turned ${(ref.quarterTurns % 4) * 90}°');
    }
    if (!ref.crop.isFull) {
      parts.add('cropped');
    }
    return parts.isEmpty ? '' : ' · ${parts.join(' · ')}';
  }

  Future<void> _trim() async {
    if (_busy || _items.isEmpty) return;
    _trimController.clear();
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          final ThemeData theme = Theme.of(context);
          final PageSelection selection = PageSelection.parse(
            _trimController.text,
            pageCount: _items.length,
          );
          final int kept = selection.pages.length;
          return AlertDialog(
            title: const Text('Trim pages'),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Keep only these pages. The rest leave the list.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _trimController,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp('[0-9, -]')),
                    ],
                    onChanged: (String _) => setDialogState(() {}),
                    onSubmitted: (String _) {
                      if (selection.isValid && kept > 0) {
                        Navigator.of(context).pop(true);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: 'All pages',
                      prefixIcon: const Icon(Icons.tag, size: 20),
                      helperText: selection.error ?? _trimHint(kept),
                      helperMaxLines: 2,
                      helperStyle: selection.error == null
                          ? null
                          : TextStyle(color: theme.colorScheme.error),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: selection.isValid && kept > 0 && kept < _items.length
                    ? () => Navigator.of(context).pop(true)
                    : null,
                child: const Text('Keep pages'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    final PageSelection selection = PageSelection.parse(
      _trimController.text,
      pageCount: _items.length,
    );
    if (!selection.isValid || selection.pages.isEmpty) return;
    final List<EditedPageRef> kept = keepEditedPages(
      _items.map((_EditPageItem item) => item.ref).toList(),
      selection.pages,
    );
    if (kept.length >= _items.length) {
      // Nothing was trimmed, for example the field was empty.
      _notify('No pages were removed');
      return;
    }
    final int removed = _items.length - kept.length;
    setState(() {
      _items
        ..clear()
        ..addAll(<_EditPageItem>[
          for (final EditedPageRef ref in kept)
            _EditPageItem(id: _nextItemId++, ref: ref),
        ]);
    });
    _notify('Trimmed $removed page${removed == 1 ? '' : 's'}');
  }

  String _trimHint(int kept) {
    if (kept == 0) return 'No pages chosen.';
    if (kept >= _items.length) return 'That keeps every page.';
    return 'Will keep $kept of ${_items.length} pages.';
  }

  Future<void> _clearAll() async {
    if (_busy || _items.isEmpty) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Clear all pages?'),
        content: const Text(
          'The list empties. Your PDF files are not changed.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep them'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    for (final _PdfSource source in _sources) {
      unawaited(source.document.dispose());
    }
    setState(() {
      _sources.clear();
      _items.clear();
      _thumbs.clear();
      _customName = null;
      _selecting = false;
      _selectedIds.clear();
    });
  }

  /// Starts picking pages. With [id], that page is picked at once.
  void _beginSelecting([int? id]) {
    if (_busy) return;
    setState(() {
      _selecting = true;
      _selectedIds.clear();
      if (id != null) _selectedIds.add(id);
    });
  }

  void _stopSelecting() {
    if (_busy) return;
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelected(int id) {
    if (_busy) return;
    setState(() {
      if (!_selectedIds.add(id)) _selectedIds.remove(id);
    });
  }

  void _selectAll() {
    if (_busy) return;
    setState(() {
      _selectedIds
        ..clear()
        ..addAll(_items.map((_EditPageItem item) => item.id));
    });
  }

  void _clearSelection() {
    if (_busy) return;
    setState(_selectedIds.clear);
  }

  /// Removes every picked page in one step. Undo puts them back where they
  /// were, in their old order.
  void _removeSelected() {
    if (_busy || _selectedIds.isEmpty) return;
    final int count = _selectedIds.length;
    final List<_EditPageItem> kept = <_EditPageItem>[];
    final List<MapEntry<int, _EditPageItem>> removed =
        <MapEntry<int, _EditPageItem>>[];
    for (int i = 0; i < _items.length; i++) {
      final _EditPageItem item = _items[i];
      if (_selectedIds.contains(item.id)) {
        removed.add(MapEntry<int, _EditPageItem>(i, item));
      } else {
        kept.add(item);
      }
    }
    setState(() {
      _items
        ..clear()
        ..addAll(kept);
      _selectedIds.clear();
      _selecting = false;
    });
    final ColorScheme scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed $count page${count == 1 ? '' : 's'}'),
          action: SnackBarAction(
            label: 'Undo',
            textColor: scheme.inversePrimary,
            onPressed: () {
              if (!mounted) return;
              setState(() {
                for (final MapEntry<int, _EditPageItem> entry in removed) {
                  _items.insert(entry.key.clamp(0, _items.length), entry.value);
                }
              });
            },
          ),
        ),
      );
  }

  void _removeAt(int index) {
    if (_busy || index < 0 || index >= _items.length) return;
    final _EditPageItem removed = _items[index];
    setState(() => _items.removeAt(index));
    final ColorScheme scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Removed 1 page'),
          action: SnackBarAction(
            label: 'Undo',
            textColor: scheme.inversePrimary,
            onPressed: () {
              if (!mounted) return;
              setState(
                () => _items.insert(index.clamp(0, _items.length), removed),
              );
            },
          ),
        ),
      );
  }

  void _reorder(int oldIndex, int newIndex) {
    if (_busy) return;
    final List<EditedPageRef> refs = moveEditedPage(
      _items.map((_EditPageItem item) => item.ref).toList(),
      oldIndex,
      newIndex,
    );
    // Keep the row ids for pages that stay, so their thumbnails and keys do
    // not flicker while dragging.
    final Map<EditedPageRef, List<_EditPageItem>> byRef =
        <EditedPageRef, List<_EditPageItem>>{};
    for (final _EditPageItem item in _items) {
      byRef.putIfAbsent(item.ref, () => <_EditPageItem>[]).add(item);
    }
    final List<_EditPageItem> next = <_EditPageItem>[];
    for (final EditedPageRef ref in refs) {
      final List<_EditPageItem>? pool = byRef[ref];
      if (pool != null && pool.isNotEmpty) {
        next.add(pool.removeAt(0));
      } else {
        next.add(_EditPageItem(id: _nextItemId++, ref: ref));
      }
    }
    setState(() {
      _items
        ..clear()
        ..addAll(next);
    });
  }

  String _suggestedFileName() {
    if (_sources.isNotEmpty) {
      final String first = _sources.first.name;
      final String stem = first.replaceFirst(RegExp(r'\.[^.]+$'), '');
      final String clean = cleanPdfStem(stem);
      if (clean.isNotEmpty) {
        return '${clean}_edited.pdf';
      }
    }
    return 'edited.pdf';
  }

  String _currentFileName() =>
      _customName == null ? _suggestedFileName() : '$_customName.pdf';

  Future<void> _rename() async {
    if (_busy) return;
    final String current = _currentFileName();
    _nameController.text = current.toLowerCase().endsWith('.pdf')
        ? current.substring(0, current.length - 4)
        : current;
    _nameController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _nameController.text.length,
    );
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Rename PDF'),
        content: TextField(
          controller: _nameController,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'File name',
            suffixText: '.pdf',
            helperText: 'Leave it empty to use the suggested name.',
          ),
          onSubmitted: (String _) => Navigator.of(context).pop(true),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Use name'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final String cleaned = cleanPdfStem(_nameController.text);
    setState(() => _customName = cleaned.isEmpty ? null : cleaned);
  }

  Future<void> _save() async {
    if (_busy || _items.isEmpty) return;
    setState(() {
      _busy = true;
      _saving = true;
      _done = 0;
      _total = _items.length;
    });
    try {
      final Uint8List bytes = await PdfEditor.build(
        documents: _sources.map((_PdfSource s) => s.document).toList(),
        pages: _items.map((_EditPageItem item) => item.ref).toList(),
        onProgress: (int done, int total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      final SaveResult result = await PdfSaver.save(
        bytes,
        _currentFileName(),
        location: _location,
      );
      if (!mounted) return;
      if (result.saved) {
        _notify(
          'Saved to ${result.displayPath ?? result.path}',
          actionLabel: isWeb ? null : 'Open',
          onAction: isWeb ? null : () => _openSaved(result),
        );
      } else {
        _notify('Save cancelled');
      }
    } catch (error) {
      if (mounted) {
        _notify('Could not save the PDF: $error', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = false;
        });
      }
    }
  }

  Future<void> _openSaved(SaveResult result) async {
    final String? path = result.path;
    if (path == null || path.isEmpty) return;
    final bool opened = await openSavedFile(path);
    if (!opened && mounted) {
      _notify(
        'Could not open the PDF. Find it at ${result.displayPath ?? path}.',
        isError: true,
      );
    }
  }

  void _notify(
    String message, {
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (mounted) {
      showNotice(
        context,
        message,
        isError: isError,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit PDF'),
        actions: <Widget>[
          if (_items.isNotEmpty && _selecting)
            IconButton(
              tooltip: 'Stop selecting',
              onPressed: _busy ? null : _stopSelecting,
              icon: const Icon(Icons.close),
            ),
          if (_items.isNotEmpty && !_selecting)
            IconButton(
              tooltip: 'Select pages',
              onPressed: _busy ? null : _beginSelecting,
              icon: const Icon(Icons.check_box_outlined),
            ),
          if (_items.isNotEmpty && !_selecting)
            IconButton(
              tooltip: 'Clear all pages',
              onPressed: _busy ? null : _clearAll,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: _items.isEmpty ? _buildEmpty(theme) : _buildEditor(theme),
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Icon(
                  Icons.edit_document,
                  size: 48,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'No PDF pages yet',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Add one or more PDFs, then merge, trim and rearrange their '
                'pages, and save the result as a new PDF.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: _busy ? null : _addPdf,
                icon: const Icon(Icons.add),
                label: const Text('Add PDF'),
              ),
              if (_busy) ...<Widget>[
                const SizedBox(height: 20),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(
                  'Opening the PDF…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditor(ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    final String pagesLabel =
        '${_items.length} page${_items.length == 1 ? '' : 's'} · '
        '${_sources.length} PDF${_sources.length == 1 ? '' : 's'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_selecting)
          _buildSelectionBar(theme)
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        pagesLabel,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Drag the handle to rearrange pages.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : _addPdf,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add PDF'),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : _trim,
                  icon: const Icon(Icons.filter_alt_outlined, size: 18),
                  label: const Text('Trim'),
                ),
              ],
            ),
          ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            itemCount: _items.length,
            onReorderItem: _reorder,
            proxyDecorator:
                (Widget child, int index, Animation<double> animation) {
                  return Material(color: Colors.transparent, child: child);
                },
            itemBuilder: (BuildContext context, int index) {
              final _EditPageItem item = _items[index];
              final _PdfSource? source =
                  item.ref.documentId >= 0 &&
                      item.ref.documentId < _sources.length
                  ? _sources[item.ref.documentId]
                  : null;
              final bool selected = _selectedIds.contains(item.id);
              return _EditPageTile(
                key: ValueKey<int>(item.id),
                position: index + 1,
                fileName: source?.name ?? 'PDF',
                originalPage: item.ref.pageNumber,
                note: _pageNote(item.ref),
                thumbnail: _thumbnail(item.ref),
                selecting: _selecting,
                selected: selected,
                onTap: _selecting ? () => _toggleSelected(item.id) : null,
                onLongPress: _selecting || _busy
                    ? null
                    : () => _beginSelecting(item.id),
                onRotate: _busy || _selecting ? null : () => _rotateAt(index),
                onCrop: _busy || _selecting ? null : () => _cropAt(index),
                onRemove: _busy || _selecting ? null : () => _removeAt(index),
              );
            },
          ),
        ),
        _buildBottomBar(theme),
      ],
    );
  }

  Widget _buildSelectionBar(ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    final int count = _selectedIds.length;
    final bool all = _items.isNotEmpty && count == _items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text('Select pages', style: theme.textTheme.titleMedium),
                Text(
                  count == 0
                      ? 'Tap pages to pick them.'
                      : '$count selected · Tap pages to change.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : (all ? _clearSelection : _selectAll),
            child: Text(all ? 'Select none' : 'Select all'),
          ),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: _busy || count == 0 ? null : _removeSelected,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(count == 0 ? 'Remove' : 'Remove ($count)'),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.picture_as_pdf_outlined,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Tooltip(
                  message: 'Rename PDF',
                  child: InkWell(
                    onTap: _busy ? null : _rename,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              _currentFileName(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _location.askEveryTime
                ? 'You pick the folder when saving.'
                : 'Saves to ${saveLocationLabel(_location)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (_busy) ...<Widget>[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _saving && _total > 0
                  ? (_done / _total).clamp(0.0, 1.0).toDouble()
                  : null,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 6),
            Text(
              _saving
                  ? (_total <= 0 || _done >= _total
                        ? 'Writing the file…'
                        : 'Page $_done of $_total')
                  : 'Opening the PDF…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy || _items.isEmpty ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(
              _busy
                  ? (_saving ? 'Making the PDF…' : 'Opening…')
                  : 'Save PDF (${_items.length} '
                        'page${_items.length == 1 ? '' : 's'})',
            ),
          ),
        ],
      ),
    );
  }
}

/// One row of the edited document: page number, thumbnail, source and the
/// remove and drag controls.
class _EditPageTile extends StatelessWidget {
  const _EditPageTile({
    required this.position,
    required this.fileName,
    required this.originalPage,
    required this.note,
    required this.thumbnail,
    this.selecting = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.onRotate,
    this.onCrop,
    this.onRemove,
    super.key,
  });

  final int position;
  final String fileName;
  final int originalPage;
  final String note;
  final Future<Uint8List?> thumbnail;
  final bool selecting;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onRotate;
  final VoidCallback? onCrop;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        color: selected ? scheme.secondaryContainer : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: <Widget>[
                if (selecting)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Checkbox(
                      value: selected,
                      visualDensity: VisualDensity.compact,
                      onChanged: (_) => onTap?.call(),
                    ),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 56,
                    height: 72,
                    color: scheme.surfaceContainerHighest,
                    child: FutureBuilder<Uint8List?>(
                      future: thumbnail,
                      builder:
                          (
                            BuildContext context,
                            AsyncSnapshot<Uint8List?> snapshot,
                          ) {
                            final Uint8List? bytes = snapshot.data;
                            if (bytes != null && bytes.isNotEmpty) {
                              return Image.memory(
                                bytes,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.low,
                              );
                            }
                            if (snapshot.hasError) {
                              return Icon(
                                Icons.broken_image_outlined,
                                color: scheme.onSurfaceVariant,
                              );
                            }
                            if (snapshot.connectionState ==
                                ConnectionState.done) {
                              return Icon(
                                Icons.broken_image_outlined,
                                color: scheme.onSurfaceVariant,
                              );
                            }
                            return const Center(
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            );
                          },
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Page $position',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$fileName · page $originalPage$note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!selecting) ...<Widget>[
                  IconButton(
                    tooltip: 'Rotate',
                    visualDensity: VisualDensity.compact,
                    onPressed: onRotate,
                    icon: const Icon(Icons.rotate_right, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Crop',
                    visualDensity: VisualDensity.compact,
                    onPressed: onCrop,
                    icon: const Icon(Icons.crop, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Remove page',
                    visualDensity: VisualDensity.compact,
                    onPressed: onRemove,
                    icon: const Icon(Icons.close, size: 20),
                  ),
                  Tooltip(
                    message: 'Drag to rearrange',
                    child: ReorderableDragStartListener(
                      index: position - 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 16,
                        ),
                        child: Icon(
                          Icons.drag_indicator,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets the person drag the corners of a crop rectangle over the page.
class _CropDialog extends StatefulWidget {
  const _CropDialog({
    required this.preview,
    required this.aspectRatio,
    required this.initial,
  });

  /// The full turned page as a JPEG, before any crop.
  final Uint8List? preview;
  final double aspectRatio;
  final CropRect initial;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  /// The smallest part of the page a crop may keep, as a fraction.
  static const double _minFraction = 0.08;
  static const double _handleSize = 30;

  late CropRect _crop = _clean(widget.initial);

  static double _clamp(double value, double low, double high) =>
      value < low ? low : (value > high ? high : value);

  static CropRect _clean(CropRect raw) {
    double left = _clamp(raw.left, 0, 1);
    double top = _clamp(raw.top, 0, 1);
    double right = _clamp(raw.right, 0, 1);
    double bottom = _clamp(raw.bottom, 0, 1);
    if (right < left + _minFraction) {
      right = math.min(1.0, left + _minFraction);
    }
    if (right < left + _minFraction) {
      left = _clamp(right - _minFraction, 0, 1);
    }
    if (bottom < top + _minFraction) {
      bottom = math.min(1.0, top + _minFraction);
    }
    if (bottom < top + _minFraction) {
      top = _clamp(bottom - _minFraction, 0, 1);
    }
    return CropRect(left: left, top: top, right: right, bottom: bottom);
  }

  /// Corner 0 is top left, 1 top right, 2 bottom left, 3 bottom right.
  void _drag(int corner, Offset delta, double width, double height) {
    if (width <= 0 || height <= 0) return;
    final double dx = delta.dx / width;
    final double dy = delta.dy / height;
    double left = _crop.left;
    double top = _crop.top;
    double right = _crop.right;
    double bottom = _crop.bottom;
    switch (corner) {
      case 0:
        left = _clamp(left + dx, 0, right - _minFraction);
        top = _clamp(top + dy, 0, bottom - _minFraction);
        break;
      case 1:
        right = _clamp(right + dx, left + _minFraction, 1);
        top = _clamp(top + dy, 0, bottom - _minFraction);
        break;
      case 2:
        left = _clamp(left + dx, 0, right - _minFraction);
        bottom = _clamp(bottom + dy, top + _minFraction, 1);
        break;
      case 3:
        right = _clamp(right + dx, left + _minFraction, 1);
        bottom = _clamp(bottom + dy, top + _minFraction, 1);
        break;
    }
    setState(() {
      _crop = CropRect(left: left, top: top, right: right, bottom: bottom);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final double aspect = widget.aspectRatio.isFinite && widget.aspectRatio > 0
        ? widget.aspectRatio
        : 1;

    return AlertDialog(
      title: const Text('Crop page'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Drag the corners to choose what to keep.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: AspectRatio(
                aspectRatio: aspect,
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    final double width = constraints.maxWidth;
                    final double height = constraints.maxHeight;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: widget.preview != null
                                ? Image.memory(
                                    widget.preview!,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                  )
                                : ColoredBox(
                                    color: scheme.surfaceContainerHighest,
                                    child: Center(
                                      child: Icon(
                                        Icons.broken_image_outlined,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _CropOverlayPainter(
                                crop: _crop,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                        for (int corner = 0; corner < 4; corner++)
                          _buildHandle(corner, width, height, scheme),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => setState(() => _crop = CropRect.full),
          child: const Text('Reset'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_crop),
          child: const Text('Apply crop'),
        ),
      ],
    );
  }

  Widget _buildHandle(
    int corner,
    double width,
    double height,
    ColorScheme scheme,
  ) {
    final double fx = (corner == 0 || corner == 2) ? _crop.left : _crop.right;
    final double fy = corner < 2 ? _crop.top : _crop.bottom;
    final double left = _clamp(
      fx * width - _handleSize / 2,
      0,
      math.max(0.0, width - _handleSize),
    );
    final double top = _clamp(
      fy * height - _handleSize / 2,
      0,
      math.max(0.0, height - _handleSize),
    );
    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (DragUpdateDetails details) =>
            _drag(corner, details.delta, width, height),
        child: Container(
          width: _handleSize,
          height: _handleSize,
          decoration: BoxDecoration(
            color: scheme.primary,
            shape: BoxShape.circle,
            border: Border.all(color: scheme.onPrimary, width: 2),
            boxShadow: const <BoxShadow>[
              BoxShadow(color: Colors.black26, blurRadius: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dims what the crop removes and draws the keep box and its thirds grid.
class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({required this.crop, required this.color});

  final CropRect crop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect area = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    final Path outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRect(area),
    );
    canvas.drawPath(outside, Paint()..color = Colors.black54);
    final Paint grid = Paint()
      ..color = Colors.white70
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    for (int i = 1; i < 3; i++) {
      final double x = area.left + area.width * i / 3;
      final double y = area.top + area.height * i / 3;
      canvas.drawLine(Offset(x, area.top), Offset(x, area.bottom), grid);
      canvas.drawLine(Offset(area.left, y), Offset(area.right, y), grid);
    }
    canvas.drawRect(
      area,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropOverlayPainter oldDelegate) =>
      oldDelegate.crop != crop || oldDelegate.color != color;
}
