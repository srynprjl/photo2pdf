import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/background_job.dart';
import '../core/build_flavor.dart';
import '../core/pdf_builder.dart';
import '../core/photo_preparation.dart';
import '../core/platform_info.dart';
import '../core/video_clip.dart';
import '../core/video_timing.dart';
import '../models/selected_image.dart';
import '../services/draft_store.dart';
import '../services/file_opener.dart';
import '../services/image_picker_service.dart';
import '../services/pdf_saver.dart';
import '../services/pdf_worker.dart';
import '../services/save_location.dart';
import '../services/settings_store.dart';
import '../services/update_check.dart';
import '../services/video_frames.dart';
import '../services/video_picker.dart';
import '../widgets/draft_banner.dart';
import '../widgets/empty_state.dart';
import '../widgets/image_card.dart';
import '../widgets/notices.dart';
import '../widgets/output_panel.dart';
import '../widgets/update_banner.dart';
import 'camera_screen.dart';
import 'settings_screen.dart';

class ConverterScreen extends StatefulWidget {
  const ConverterScreen({this.active = true, super.key});

  /// False while the other tab is showing: a desktop drop target keeps
  /// receiving files even when it is out of sight.
  final bool active;

  @override
  State<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends State<ConverterScreen> {
  final List<SelectedImage> _images = <SelectedImage>[];

  // Photos land in the PDF as they came out of the camera roll: a page the
  // shape of the photo, edge to edge. A4 and Letter are there for anyone who
  // wants a sheet with a border instead.
  PdfSettings _settings = const PdfSettings(
    pageSize: PageSizeMode.fitImage,
    marginMm: 0,
  );
  PhotoSource _photoSource = PhotoSource.gallery;
  SaveLocation _saveLocation = const SaveLocation();
  bool _busy = false;

  /// How many picked photos are still being prepared for the list, and how
  /// far the job has got. A total of zero means nothing is loading.
  int _loadingDone = 0;
  int _loadingTotal = 0;

  bool get _loading => _loadingTotal > 0;

  /// True while a video dialog or frame job is in progress.
  bool _videoFlow = false;

  /// Whether video-to-pages is offered; off by default in Settings,
  /// Experimental.
  bool _videoEnabled = false;

  /// Set by the Stop button while video frames are being made.
  bool _cancelLoad = false;

  /// True only while a job can stop between frames.
  bool _loadingCancellable = false;

  /// True while anything owns the photo list: a PDF build or a photo load.
  bool get _locked => _busy || _loading || _videoFlow;

  /// The line the loading bar shows, such as "Loading page 2 of 5…".
  String get _loadingLabel => _loadingTotal <= 0
      ? 'Loading photos…'
      : 'Loading page '
            '${(_loadingDone + 1).clamp(1, _loadingTotal)} of '
            '$_loadingTotal…';

  /// 0..1 for the loading bar; `null` when there is nothing to divide by.
  double? get _loadingFraction => _loadingTotal <= 0
      ? null
      : (_loadingDone / _loadingTotal).clamp(0.0, 1.0).toDouble();

  /// Set while a PDF is being built, so the panel can count pages.
  PdfProgress? _progress;

  /// A file is hovering over the window, on desktop.
  bool _dragging = false;

  /// The settings screen sits on top, so drops there are not ours.
  bool _settingsOpen = false;

  /// The desktop window and the browser page both take dropped files; a phone
  /// has no window to drop onto.
  static final bool _canDropFiles = isDesktopOS || isWeb;

  /// The camera plugin only covers phones, so the buttons stay hidden on
  /// desktop rather than opening a screen that cannot show a preview.
  static final bool _canTakePhotos = isPhoneOS;

  /// What the last visit left behind, waiting for a yes or a no.
  List<SelectedImage>? _draft;

  /// Set when GitHub has a newer release than this build.
  AppRelease? _release;

  /// Never persisted: a PDF password should not sit in the app's preferences.
  String? _password;

  /// Lives with the screen: the dialog is gone before its text is read, and a
  /// controller disposed any earlier trips a framework assertion.
  final TextEditingController _passwordController = TextEditingController();

  /// The name typed in the rename dialog, without `.pdf`. Null means the
  /// suggested name is used.
  String? _customName;

  final TextEditingController _nameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _restoreSettings();
    _restoreDraft();
    // A store build is updated by the store; offering a download here would
    // point people away from it, which F-Droid does not allow.
    if (!isFdroidBuild) {
      _checkForUpdate();
    }
  }

  /// Asks GitHub for the latest release, once, in the background. The banner is
  /// a courtesy: offline, rate-limited and "no releases yet" all look the
  /// same here, which is nothing at all.
  Future<void> _checkForUpdate() async {
    final AppRelease? release = await UpdateCheck.instance.check();
    if (!mounted || release == null) return;
    final String? dismissed = await SettingsStore.instance
        .loadDismissedUpdate();
    if (!mounted || dismissed == release.version) return;
    setState(() => _release = release);
  }

  void _dismissUpdate() {
    final AppRelease? release = _release;
    setState(() => _release = null);
    if (release != null) {
      SettingsStore.instance.saveDismissedUpdate(release.version);
    }
  }

  Future<void> _openRelease() async {
    final AppRelease? release = _release;
    if (release == null) return;
    try {
      final Uri page = Uri.parse(release.url);
      // The address comes from a network answer, so only a plain https page is
      // opened; anything else is refused rather than handed to the browser.
      if (page.scheme != 'https' || page.host.isEmpty) {
        _notify('Could not open the release page.', isError: true);
        return;
      }
      final bool opened = await launchUrl(
        page,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        _notify('Could not open ${release.url}', isError: true);
      }
    } catch (error) {
      _notify('Could not open the release page: $error', isError: true);
    }
  }

  /// The photo list lives on disk between runs, so a long selection is not
  /// lost to a restart, a rotation that runs the app out of memory, or a swipe
  /// away from the app.
  Future<void> _restoreDraft() async {
    final List<SelectedImage> saved = await DraftStore.instance.load();
    if (!mounted || saved.isEmpty) return;
    setState(() => _draft = saved);
  }

  /// Mirrors the list to disk after every change; failures are silent by
  /// design, since the photos in memory are still the truth.
  void _persist() {
    DraftStore.instance.save(List<SelectedImage>.of(_images));
  }

  void _continueDraft() {
    final List<SelectedImage>? draft = _draft;
    if (draft == null) return;
    setState(() {
      _images.addAll(draft);
      _draft = null;
    });
    _persist();
    _notify('Brought back ${draft.length} photo(s)');
  }

  void _discardDraft() {
    setState(() => _draft = null);
    DraftStore.instance.clear();
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _restoreSettings() async {
    final PdfSettings? saved = await SettingsStore.instance.load();
    final SaveLocation location = await SettingsStore.instance
        .loadSaveLocation();
    final PhotoSource source = await SettingsStore.instance.loadPhotoSource();
    final bool videoEnabled = await SettingsStore.instance.loadVideoEnabled();
    if (!mounted) return;
    setState(() {
      if (saved != null) {
        _settings = saved;
      }
      _saveLocation = location;
      _photoSource = source;
      _videoEnabled = videoEnabled;
    });
  }

  Future<void> _openSettings() async {
    setState(() => _settingsOpen = true);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => const SettingsScreen(),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _settingsOpen = false);
      }
    }
    if (!mounted) return;
    final SaveLocation location = await SettingsStore.instance
        .loadSaveLocation();
    final PhotoSource source = await SettingsStore.instance.loadPhotoSource();
    final bool videoEnabled = await SettingsStore.instance.loadVideoEnabled();
    if (!mounted) return;
    setState(() {
      _saveLocation = location;
      _photoSource = source;
      _videoEnabled = videoEnabled;
    });
  }

  /// A choice made in the panel: apply it, then remember it.
  void _applySettings(PdfSettings next) {
    setState(() => _settings = next);
    _rememberSettings();
  }

  void _dragMargin(double marginMm) {
    setState(() => _settings = _settings.copyWith(marginMm: marginMm));
  }

  void _rememberSettings() {
    SettingsStore.instance.save(_settings);
  }

  Future<void> _editPassword() async {
    _passwordController.text = _password ?? '';
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(
          _password == null ? 'Protect with a password' : 'Change the password',
        ),
        content: TextField(
          controller: _passwordController,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Password',
            helperText: 'Asked for when the PDF is opened. Never saved.',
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
            child: const Text('Use password'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final String value = _passwordController.text;
    setState(() => _password = value.isEmpty ? null : value);
  }

  /// Asks for the name of the next PDF. The name is kept for the rest of the
  /// visit, so it only has to be typed once.
  Future<void> _renamePdf() async {
    if (_locked) return;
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

  int get _totalBytes => _images.fold(
    0,
    (int total, SelectedImage image) => total + image.byteSize,
  );

  @override
  Widget build(BuildContext context) {
    final Widget page = CallbackShortcuts(
      // A keyboard is quicker than the mouse for the two things this screen is
      // for. Both the Control and the Command spelling work, so the same keys
      // fit Linux, Windows and macOS.
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyO, control: true):
            _addImages,
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): _addImages,
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _createPdf,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _createPdf,
      },
      child: Focus(autofocus: true, child: _buildScaffold(context)),
    );

    if (!_canDropFiles) {
      return page;
    }

    return DropTarget(
      enable: widget.active && !_locked && !_settingsOpen,
      onDragEntered: (DropEventDetails details) {
        if (!_locked) {
          setState(() => _dragging = true);
        }
      },
      onDragExited: (DropEventDetails details) =>
          setState(() => _dragging = false),
      onDragDone: (DropDoneDetails details) {
        setState(() => _dragging = false);
        _addDropped(details.files);
      },
      child: Stack(
        children: <Widget>[
          page,
          if (_dragging) const Positioned.fill(child: _DropHint()),
        ],
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Photo2PDF'),
        actions: <Widget>[
          if (_canTakePhotos)
            IconButton(
              tooltip: 'Take a photo',
              onPressed: _locked ? null : _takePhotos,
              icon: const Icon(Icons.photo_camera_outlined),
            ),
          if (_images.isNotEmpty)
            IconButton(
              tooltip: 'Clear all photos',
              onPressed: _locked ? null : _clearAll,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          IconButton(
            tooltip: 'Settings',
            onPressed: _locked ? null : _openSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final Widget panel = OutputPanel(
              settings: _settings,
              password: _password,
              busy: _busy,
              progress: _progress,
              photoCount: _images.length,
              fileName: _currentFileName(),
              location: _saveLocation,
              onSettingsChanged: _applySettings,
              onMarginChanged: _dragMargin,
              onMarginChangeEnd: _rememberSettings,
              onEditPassword: _editPassword,
              onRemovePassword: () => setState(() => _password = null),
              onCreate: _createPdf,
              onRename: _renamePdf,
              onAddPhotos: _addImages,
              onTakePhoto: _canTakePhotos ? _takePhotos : null,
              onAddVideo: _videoEnabled ? _addVideos : null,
              loading: _loading,
              loadingLabel: _loading ? _loadingLabel : null,
              loadingFraction: _loading ? _loadingFraction : null,
              // A browser has no isolates, so the build ties up this tab; say so
              // rather than letting the window look hung.
              busyNote: kIsWeb
                  ? 'The browser builds the PDF in this tab, so it is busy '
                        'until the file is ready. Keep the tab open.'
                  : null,
            );

            if (constraints.maxWidth >= 840) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: _buildImageArea(context)),
                    const SizedBox(width: 24),
                    SizedBox(width: 340, child: panel),
                  ],
                ),
              );
            }

            return Column(
              children: <Widget>[
                Expanded(child: _buildImageArea(context)),
                // Nothing to convert yet: the empty state is the whole screen,
                // rather than a sliver above a panel of options.
                if (_images.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: ConstrainedBox(
                      // The panel scrolls its own settings and keeps the buttons
                      // visible, so this only has to leave the list some room.
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight * 0.65,
                      ),
                      child: panel,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildImageArea(BuildContext context) {
    final Widget area = _images.isEmpty
        ? EmptyState(
            onAddImages: _locked ? null : _addImages,
            onAddVideo: _videoEnabled && !_locked ? _addVideos : null,
            onTakePhoto: _canTakePhotos && !_locked ? _takePhotos : null,
          )
        : _buildPhotoList(context);

    final AppRelease? release = _release;
    final List<SelectedImage>? draft = _draft;
    final bool loading = _loading;
    if (release == null && draft == null && !loading) {
      return area;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (release != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: UpdateBanner(
              release: release,
              onOpen: _openRelease,
              onDismiss: _dismissUpdate,
            ),
          ),
        if (draft != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: DraftBanner(
              photos: draft,
              onContinue: _continueDraft,
              onDiscard: _discardDraft,
            ),
          ),
        if (loading)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: _LoadingBanner(
              label: _loadingLabel,
              fraction: _loadingFraction,
              onCancel: _loadingCancellable ? _cancelVideoLoad : null,
            ),
          ),
        Expanded(child: area),
      ],
    );
  }

  Widget _buildPhotoList(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '${_images.length} '
                      'photo${_images.length == 1 ? '' : 's'} · '
                      '${formatBytes(_totalBytes)}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Drag the handle to change the page order.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _locked ? null : _clearAll,
                icon: const Icon(Icons.clear_all, size: 18),
                label: const Text('Clear all'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(bottom: 8, top: 2),
            itemCount: _images.length,
            onReorderItem: _reorder,
            proxyDecorator:
                (Widget child, int index, Animation<double> animation) {
                  return Material(color: Colors.transparent, child: child);
                },
            itemBuilder: (BuildContext context, int index) {
              final SelectedImage image = _images[index];
              return ImageCard(
                key: ValueKey<int>(image.id),
                image: image,
                position: index + 1,
                onRemove: _locked ? null : () => _remove(image.id),
                onRotate: _locked ? null : () => _rotate(image),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Moves the loading bar as each picked photo is prepared. The first call
  /// starts it; the rest move it along.
  void _advanceLoading(int done, int total) {
    if (!mounted || total <= 0) return;
    setState(() {
      _loadingDone = done;
      _loadingTotal = total;
    });
  }

  void _endLoading() {
    if (!mounted) return;
    setState(() {
      _loadingDone = 0;
      _loadingTotal = 0;
      _loadingCancellable = false;
    });
  }

  /// Asks the frame job to stop after the frame it is on.
  void _cancelVideoLoad() {
    _cancelLoad = true;
  }

  /// Turns videos into pages: one page per chosen time.
  Future<void> _addVideos() async {
    if (_locked) return;
    if (!_videoEnabled) {
      _notify(
        'Videos are off. Turn Add video on in Settings, Experimental.',
        isError: true,
      );
      return;
    }
    try {
      final List<VideoClip> clips = await VideoPickerService.pick();
      if (!mounted || clips.isEmpty) return;
      await _loadVideos(clips);
    } catch (error) {
      _notify('Could not open the videos: $error', isError: true);
    }
  }

  Future<void> _loadVideos(List<VideoClip> clips) async {
    if (_videoFlow) return;
    setState(() => _videoFlow = true);
    try {
      for (final VideoClip clip in clips) {
        if (!mounted) return;
        double? seconds;
        try {
          seconds = await VideoFrameService.duration(clip);
        } on VideoToolMissing {
          _notify(
            'Videos need ffmpeg. Install ffmpeg, then try again.',
            isError: true,
          );
          return;
        } on VideoReadException catch (error) {
          _notify(
            'Could not read ${clip.label}: ${error.message}',
            isError: true,
          );
          continue;
        } catch (error) {
          _notify('Could not read ${clip.label}: $error', isError: true);
          continue;
        }
        if (!mounted) return;
        if (seconds == null || seconds <= 0) {
          _notify('Could not read the length of ${clip.label}.', isError: true);
          continue;
        }
        final double length = seconds;

        final _VideoChoice? choice = await showDialog<_VideoChoice>(
          context: context,
          builder: (BuildContext context) =>
              _VideoOptionsDialog(name: clip.label, durationSeconds: length),
        );
        if (choice == null || !mounted) return;

        final List<double> times = videoFrameTimes(
          durationSeconds: length,
          intervalSeconds: choice.intervalSeconds,
          maxPages: choice.maxPages,
        );
        if (times.isEmpty) {
          continue;
        }

        final ({List<Uint8List?> frames, bool cancelled}) result;
        try {
          result = await _extractFrames(clip, times, choice.width);
        } on VideoToolMissing {
          _notify(
            'Videos need ffmpeg. Install ffmpeg, then try again.',
            isError: true,
          );
          return;
        } on VideoReadException catch (error) {
          _notify(
            'Could not read ${clip.label}: ${error.message}',
            isError: true,
          );
          continue;
        } catch (error) {
          _notify('Could not read ${clip.label}: $error', isError: true);
          continue;
        }
        if (!mounted) return;

        final List<Uint8List> good = <Uint8List>[];
        final List<String> names = <String>[];
        for (int i = 0; i < result.frames.length; i++) {
          final Uint8List? bytes = result.frames[i];
          if (bytes == null || bytes.isEmpty) continue;
          good.add(bytes);
          names.add(videoFrameName(clip.name, times[i]));
        }

        if (good.isNotEmpty) {
          final List<PreparedPhoto?> prepared = await runInBackground(
            () => preparePhotoList(good),
          );
          if (!mounted) return;
          final List<SelectedImage> pages = <SelectedImage>[];
          for (int i = 0; i < prepared.length; i++) {
            final PreparedPhoto? photo = prepared[i];
            if (photo == null) continue;
            pages.add(
              ImagePickerService.instance.fromPrepared(photo, names[i]),
            );
          }
          if (pages.isNotEmpty) {
            setState(() => _images.addAll(pages));
            _persist();
            _notify(
              'Added ${pages.length} '
              'page${pages.length == 1 ? '' : 's'} from ${clip.label}',
            );
          }
        }
        if (result.frames.isEmpty && !result.cancelled) {
          _notify('Could not read frames from ${clip.label}.', isError: true);
        }
        if (result.cancelled) return;
      }
    } finally {
      if (mounted) {
        setState(() => _videoFlow = false);
      }
    }
  }

  Future<({List<Uint8List?> frames, bool cancelled})> _extractFrames(
    VideoClip clip,
    List<double> times,
    int width,
  ) async {
    _cancelLoad = false;
    if (mounted) {
      setState(() {
        _loadingDone = 0;
        _loadingTotal = times.length;
        _loadingCancellable = true;
      });
    }
    try {
      final List<Uint8List?> frames = await VideoFrameService.extract(
        clip,
        times,
        width: width,
        onProgress: _advanceLoading,
        isCancelled: () => _cancelLoad,
      );
      return (frames: frames, cancelled: _cancelLoad);
    } finally {
      _cancelLoad = false;
      if (mounted) {
        setState(() {
          _loadingDone = 0;
          _loadingTotal = 0;
          _loadingCancellable = false;
        });
      }
    }
  }

  Future<void> _addImages() async {
    if (_locked) return;
    try {
      // The camera plugin has no desktop build, so a saved Camera choice falls
      // back to the gallery if the app is ever opened somewhere else.
      final bool wantsCamera = _photoSource == PhotoSource.camera && isPhoneOS;
      if (wantsCamera) {
        final List<Uint8List> shots = await CameraScreen.open(context);
        if (!mounted || shots.isEmpty) return;
        _ingest(
          await ImagePickerService.instance.addCaptures(
            shots,
            onProgress: _advanceLoading,
          ),
        );
        return;
      }

      _ingest(
        await ImagePickerService.instance.pick(
          source: _photoSource,
          onProgress: _advanceLoading,
        ),
      );
    } catch (error) {
      _notify('Could not open the images: $error', isError: true);
    } finally {
      _endLoading();
    }
  }

  /// The camera in the app itself, one page after another. The shots go
  /// through exactly the same path as picked files, so they are added as the
  /// camera recorded them.
  Future<void> _takePhotos() async {
    if (_locked) return;
    try {
      final List<Uint8List> shots = await CameraScreen.open(context);
      if (!mounted || shots.isEmpty) return;
      _ingest(
        await ImagePickerService.instance.addCaptures(
          shots,
          onProgress: _advanceLoading,
        ),
      );
    } catch (error) {
      _notify('Could not open the camera: $error', isError: true);
    } finally {
      _endLoading();
    }
  }

  /// Photos dragged from the file manager onto the window, or from the desktop
  /// onto the page in a browser.
  Future<void> _addDropped(List<DropItem> files) async {
    if (_locked || files.isEmpty) return;
    final List<DropItemFile> photos = <DropItemFile>[];
    final List<DropItemFile> videos = <DropItemFile>[];
    for (final DropItem item in files) {
      if (item is DropItemFile && isVideoName(item.name)) {
        videos.add(item);
      } else if (item is DropItemFile) {
        photos.add(item);
      }
    }

    if (photos.isNotEmpty) {
      try {
        _ingest(
          await ImagePickerService.instance.addDropped(
            photos.cast<DropItem>(),
            onProgress: _advanceLoading,
          ),
        );
      } catch (error) {
        _notify('Could not read the dropped files: $error', isError: true);
      } finally {
        _endLoading();
      }
    }

    if (videos.isEmpty || !mounted) return;
    if (!_videoEnabled) {
      _notify(
        'Videos are off. Turn Add video on in Settings, Experimental.',
        isError: true,
      );
      return;
    }
    try {
      final List<VideoClip> clips = <VideoClip>[];
      for (final DropItemFile item in videos) {
        if (!kIsWeb && item.path.isNotEmpty && !item.path.startsWith('blob:')) {
          clips.add(
            VideoClip(
              name: item.name,
              path: item.path,
              mimeType: item.mimeType,
            ),
          );
        } else {
          clips.add(
            VideoClip(
              name: item.name.isEmpty ? 'video' : item.name,
              bytes: await item.readAsBytes(),
              mimeType: item.mimeType,
            ),
          );
        }
      }
      if (!mounted || clips.isEmpty) return;
      await _loadVideos(clips);
    } catch (error) {
      _notify('Could not read the dropped videos: $error', isError: true);
    }
  }

  /// Adds whatever came back from a picker or a drop, and says what happened.
  void _ingest(PickedImages? picked) {
    if (picked == null || !mounted) return;

    setState(() => _images.addAll(picked.images));
    _persist();

    if (picked.rejected.isNotEmpty) {
      final String names = picked.rejected.take(2).join(', ');
      final String suffix = picked.rejected.length > 2 ? '…' : '';
      _notify(
        'Skipped ${picked.rejected.length} unsupported file(s): $names$suffix',
        isError: true,
      );
    } else if (picked.images.isNotEmpty) {
      _notify('Added ${picked.images.length} photo(s)');
    }
  }

  Future<void> _createPdf() async {
    if (_images.isEmpty || _locked) return;
    final int total = _images.length;
    setState(() {
      _busy = true;
      _progress = PdfProgress(done: 0, total: total);
    });

    try {
      // Built on a background isolate: a dozen photos is seconds of encoding,
      // and the window has to keep scrolling while that happens.
      final Uint8List bytes = await PdfWorker.build(
        List<SelectedImage>.of(_images),
        PdfOptions(
          pageSize: _settings.pageSize,
          marginMm: _settings.marginMm,
          orientation: _settings.orientation,
          imageFit: _settings.imageFit,
          compression: _settings.compression,
          password: _password,
        ),
        onProgress: (PdfProgress progress) {
          if (mounted) {
            setState(() => _progress = progress);
          }
        },
      );
      if (!mounted) return;

      final SaveResult result = await PdfSaver.save(
        bytes,
        _currentFileName(),
        location: _saveLocation,
      );
      if (!mounted) return;

      if (result.saved) {
        _notify(
          'Saved to ${result.displayPath ?? result.path}'
          '${_password == null ? '' : ' (password protected)'}',
          // A browser download cannot be reopened from the page.
          actionLabel: isWeb ? null : 'Open',
          onAction: isWeb ? null : () => _openSaved(result),
        );
      } else {
        _notify('Save cancelled');
      }
    } catch (error) {
      _notify('Could not create the PDF: $error', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  /// Turns one photo a quarter turn, in place in the list.
  ///
  /// The row is found by id after the turn, not by index: the isolate runs long
  /// enough for a drag to have moved it.
  Future<void> _rotate(SelectedImage image) async {
    if (_locked) return;
    try {
      final SelectedImage turned = await ImagePickerService.instance
          .rotateQuarterTurn(image);
      if (!mounted) return;
      final int index = _images.indexWhere(
        (SelectedImage item) => item.id == turned.id,
      );
      if (index < 0) return;
      setState(() => _images[index] = turned);
      _persist();
    } catch (error) {
      _notify('Could not rotate the photo: $error', isError: true);
    }
  }

  void _remove(int id) {
    setState(
      () => _images.removeWhere((SelectedImage image) => image.id == id),
    );
    _persist();
  }

  /// Beyond a photo or two, wiping the list asks first: the undo button only
  /// lives for a few seconds, so a mis-tap after that is a lost selection.
  static const int _confirmClearFrom = 3;

  Future<void> _clearAll() async {
    if (_images.isEmpty || _locked) return;

    if (_images.length >= _confirmClearFrom) {
      final int count = _images.length;
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: Text('Clear $count photos?'),
          content: const Text(
            'Every photo leaves the list. You can still undo right after.',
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
    }

    _clearNow();
  }

  /// Empties the list and offers one tap of undo in case it was a slip.
  void _clearNow() {
    if (_images.isEmpty || _locked) return;
    final List<SelectedImage> removed = List<SelectedImage>.of(_images);
    setState(_images.clear);
    _persist();

    final ColorScheme scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Cleared ${removed.length} photo${removed.length == 1 ? '' : 's'}',
          ),
          action: SnackBarAction(
            label: 'Undo',
            textColor: scheme.inversePrimary,
            onPressed: () {
              if (!mounted) return;
              setState(() => _images.insertAll(0, removed));
              _persist();
            },
          ),
        ),
      );
  }

  void _reorder(int oldIndex, int newIndex) {
    // onReorderItem already adjusts newIndex for the removed item.
    setState(() {
      final SelectedImage image = _images.removeAt(oldIndex);
      _images.insert(newIndex, image);
    });
    _persist();
  }

  /// Opens the PDF that was just saved, with the app the system uses for it.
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

  /// The name the next PDF gets: what the person typed, or the suggestion.
  String _currentFileName() =>
      _customName == null ? _suggestedFileName() : '$_customName.pdf';

  String _suggestedFileName() {
    if (_images.length == 1) {
      final String stem = _images.first.name.replaceFirst(
        RegExp(r'\.[^.]+$'),
        '',
      );
      if (stem.isNotEmpty) {
        return '$stem.pdf';
      }
    }
    final DateTime now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'photo2pdf_${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}.pdf';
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
}

/// Shown above the photo list while picked photos are still being prepared.
class _LoadingBanner extends StatelessWidget {
  const _LoadingBanner({
    required this.label,
    required this.fraction,
    this.onCancel,
  });

  final String label;
  final double? fraction;

  /// Given only while the job can stop between frames.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
                if (onCancel != null)
                  TextButton(onPressed: onCancel, child: const Text('Stop')),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: fraction,
              borderRadius: BorderRadius.circular(4),
              color: scheme.onSecondaryContainer,
              backgroundColor: scheme.onSecondaryContainer.withValues(
                alpha: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the video dialog asked for.
class _VideoChoice {
  const _VideoChoice({
    required this.intervalSeconds,
    required this.maxPages,
    required this.width,
  });

  final double intervalSeconds;
  final int maxPages;
  final int width;
}

/// Chooses how a video becomes pages: how often a frame is taken, the most
/// pages it may make, and how wide each page is.
class _VideoOptionsDialog extends StatefulWidget {
  const _VideoOptionsDialog({
    required this.name,
    required this.durationSeconds,
  });

  final String name;
  final double durationSeconds;

  @override
  State<_VideoOptionsDialog> createState() => _VideoOptionsDialogState();
}

class _VideoOptionsDialogState extends State<_VideoOptionsDialog> {
  double _interval = 1;
  int _maxPages = 25;
  int _width = 1280;

  static const List<double> _intervals = <double>[0.5, 1, 2, 5, 10];
  static const List<int> _pageChoices = <int>[10, 25, 50, 100];
  static const List<int> _widths = <int>[640, 1280, 1920];

  int get _pageCount => videoFrameTimes(
    durationSeconds: widget.durationSeconds,
    intervalSeconds: _interval,
    maxPages: _maxPages,
  ).length;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int count = _pageCount;

    return AlertDialog(
      title: const Text('Video to pages'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '${widget.name} · ${videoTimeLabel(widget.durationSeconds)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Text('One page every', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final double value in _intervals)
                    ChoiceChip(
                      label: Text(
                        value == value.roundToDouble()
                            ? '${value.round()} s'
                            : '$value s',
                      ),
                      selected: _interval == value,
                      onSelected: (bool selected) {
                        if (selected) setState(() => _interval = value);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Most pages', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final int value in _pageChoices)
                    ChoiceChip(
                      label: Text('$value'),
                      selected: _maxPages == value,
                      onSelected: (bool selected) {
                        if (selected) setState(() => _maxPages = value);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Page width', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final int value in _widths)
                    ChoiceChip(
                      label: Text('$value px'),
                      selected: _width == value,
                      onSelected: (bool selected) {
                        if (selected) setState(() => _width = value);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'About $count page${count == 1 ? '' : 's'}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            _VideoChoice(
              intervalSeconds: _interval,
              maxPages: _maxPages,
              width: _width,
            ),
          ),
          child: const Text('Add pages'),
        ),
      ],
    );
  }
}

/// Covers the window while a file is held over it, so the drop has a target.
class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: ColoredBox(
        color: scheme.primaryContainer.withValues(alpha: 0.7),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.add_photo_alternate_outlined,
                size: 48,
                color: scheme.onPrimaryContainer,
              ),
              const SizedBox(height: 12),
              Text(
                'Drop the photos here',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: scheme.onPrimaryContainer),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
