import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform_info.dart';
import '../services/image_picker_service.dart';
import '../services/save_location.dart';
import '../services/settings_store.dart';

/// Where photos come from, and where finished PDFs land.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SaveLocation _location = const SaveLocation();
  PhotoSource _photoSource = PhotoSource.gallery;
  bool _videoEnabled = false;
  bool _ready = false;

  bool get _isPhone => isPhoneOS;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final SaveLocation saved = await SettingsStore.instance.loadSaveLocation();
    final PhotoSource source = await SettingsStore.instance.loadPhotoSource();
    final bool videoEnabled = await SettingsStore.instance.loadVideoEnabled();
    if (!mounted) return;
    setState(() {
      _location = saved;
      _photoSource = source;
      _videoEnabled = videoEnabled;
      _ready = true;
    });
  }

  void _setPhotoSource(PhotoSource source) {
    setState(() => _photoSource = source);
    SettingsStore.instance.savePhotoSource(source);
  }

  void _setLocation(SaveLocation next) {
    setState(() => _location = next);
    SettingsStore.instance.saveSaveLocation(next);
  }

  void _setVideoEnabled(bool enabled) {
    setState(() => _videoEnabled = enabled);
    SettingsStore.instance.saveVideoEnabled(enabled);
  }

  Future<void> _pickFolder() async {
    final String? chosen = await getDirectoryPath(
      initialDirectory: _location.folder ?? defaultSaveFolder(),
      confirmButtonText: 'Use this folder',
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;

    _setLocation(_location.copyWith(folder: chosen));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('PDFs will go to ${prettyPath(chosen)}')),
      );
  }

  void _useDefaultFolder() {
    _setLocation(_location.resetFolder());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('PDFs will go to ${prettyPath(defaultSaveFolder())}'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Settings'),
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: 'General'),
              Tab(text: 'Experimental'),
            ],
          ),
        ),
        body: !_ready
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: <Widget>[_buildGeneral(), _buildExperimental()],
              ),
      ),
    );
  }

  Widget _buildGeneral() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const _SectionTitle('Photos'),
        _PhotoSourceCard(
          source: _photoSource,
          onChanged: _setPhotoSource,
          allowCamera: _isPhone,
        ),
        const SizedBox(height: 20),
        const _SectionTitle('Save location'),
        if (isWeb)
          const Card(
            child: ListTile(
              leading: Icon(Icons.file_download_outlined),
              title: Text('Downloads'),
              subtitle: Text(
                'A web page cannot write to a folder. Each PDF is a '
                'download, and the browser decides where it goes.',
              ),
            ),
          )
        else ...<Widget>[
          _SaveLocationCard(
            location: _location,
            isPhone: _isPhone,
            onChangeFolder: _pickFolder,
            onUseDefaultFolder: _location.folder == null
                ? null
                : _useDefaultFolder,
            onAskEveryTime: (bool value) =>
                _setLocation(_location.copyWith(askEveryTime: value)),
          ),
          const SizedBox(height: 12),
          _Hint(
            _isPhone
                ? 'Android only lets an app write into its own folder '
                      'in Downloads without asking. Turn on "Ask each '
                      'time" to put a PDF somewhere else.'
                : 'Turning this off keeps PDFs in the folder above, so '
                      'one tap is enough to save.',
          ),
        ],
      ],
    );
  }

  Widget _buildExperimental() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const _SectionTitle('Experimental'),
        Card(
          child: SwitchListTile(
            value: _videoEnabled,
            onChanged: _setVideoEnabled,
            secondary: const Icon(Icons.movie_outlined),
            title: const Text('Add video'),
            subtitle: Text(
              _videoEnabled
                  ? 'The Add video button is shown. Dropped videos also '
                        'become pages.'
                  : 'Off. The Add video button is hidden. Turn it on to make '
                        'PDF pages from video frames.',
            ),
          ),
        ),
        const SizedBox(height: 12),
        const _Hint(
          'Testing feature. Videos are read with ffmpeg on a computer, and '
          'with the system media reader on Android. A browser must support the '
          'video format.',
        ),
      ],
    );
  }
}

class _PhotoSourceCard extends StatelessWidget {
  const _PhotoSourceCard({
    required this.source,
    required this.onChanged,
    required this.allowCamera,
  });

  final PhotoSource source;
  final ValueChanged<PhotoSource> onChanged;

  /// The camera plugin only covers phones and the web.
  final bool allowCamera;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SegmentedButton<PhotoSource>(
              segments: <ButtonSegment<PhotoSource>>[
                const ButtonSegment<PhotoSource>(
                  value: PhotoSource.gallery,
                  icon: Icon(Icons.photo_library_outlined),
                  label: Text('Gallery'),
                ),
                const ButtonSegment<PhotoSource>(
                  value: PhotoSource.files,
                  icon: Icon(Icons.folder_open_outlined),
                  label: Text('Files'),
                ),
                if (allowCamera)
                  const ButtonSegment<PhotoSource>(
                    value: PhotoSource.camera,
                    icon: Icon(Icons.photo_camera_outlined),
                    label: Text('Camera'),
                  ),
              ],
              selected: <PhotoSource>{source},
              onSelectionChanged: (Set<PhotoSource> selection) =>
                  onChanged(selection.first),
            ),
            const SizedBox(height: 12),
            _Hint(switch (source) {
              PhotoSource.gallery =>
                'Add photos opens the gallery, the fastest way in on a phone.',
              PhotoSource.files =>
                'Add photos opens the file browser, for downloads and unusual '
                    'formats.',
              PhotoSource.camera =>
                'Add photos opens the camera, so pages can be shot as you go.',
            }),
          ],
        ),
      ),
    );
  }
}

class _SaveLocationCard extends StatelessWidget {
  const _SaveLocationCard({
    required this.location,
    required this.isPhone,
    required this.onChangeFolder,
    required this.onUseDefaultFolder,
    required this.onAskEveryTime,
  });

  final SaveLocation location;
  final bool isPhone;

  /// Only desktop can choose a folder; a phone writes to Downloads instead.
  final VoidCallback onChangeFolder;

  /// `null` when the default folder is already in use.
  final VoidCallback? onUseDefaultFolder;

  final ValueChanged<bool> onAskEveryTime;

  @override
  Widget build(BuildContext context) {
    final String folderText = isPhone
        ? 'Downloads/$androidSaveFolder'
        : prettyPath(location.folder ?? defaultSaveFolder());

    return Card(
      child: Column(
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('Folder'),
            subtitle: Text(folderText),
            trailing: isPhone
                ? null
                : TextButton(
                    onPressed: onChangeFolder,
                    child: const Text('Change'),
                  ),
          ),
          if (onUseDefaultFolder != null)
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text('Use the default folder'),
              subtitle: Text(prettyPath(defaultSaveFolder())),
              onTap: onUseDefaultFolder,
            ),
          const Divider(height: 1),
          SwitchListTile(
            value: location.askEveryTime,
            onChanged: onAskEveryTime,
            secondary: const Icon(Icons.save_as_outlined),
            title: const Text('Ask each time'),
            subtitle: Text(
              location.askEveryTime
                  ? 'The save dialog opens for every PDF.'
                  : 'PDFs are written straight to the folder above.',
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

/// The grey line of explanation under a control.
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
