import 'package:material_ui/material_ui.dart';

import '../core/pdf_builder.dart';
import '../services/pdf_worker.dart';
import '../services/save_location.dart';
import '../services/settings_store.dart';

/// Everything that decides what the PDF looks like, plus the two buttons that
/// act on the photo list.
///
/// The screen owns the values, so a change here is one callback away from
/// the state and the settings store. Only the open/closed state of the
/// settings lives here: it starts closed so the panel stays short.
class OutputPanel extends StatefulWidget {
  const OutputPanel({
    required this.settings,
    required this.password,
    required this.busy,
    required this.progress,
    required this.photoCount,
    required this.fileName,
    required this.location,
    required this.onSettingsChanged,
    required this.onMarginChanged,
    required this.onMarginChangeEnd,
    required this.onEditPassword,
    required this.onRemovePassword,
    required this.onCreate,
    required this.onRename,
    required this.onAddPhotos,
    this.onTakePhoto,
    this.onAddVideo,
    this.busyNote,
    this.loading = false,
    this.loadingLabel,
    this.loadingFraction,
    super.key,
  });

  final PdfSettings settings;

  /// `null` when the PDF should be left open.
  final String? password;

  final bool busy;

  /// How far the build has got, while one is running.
  final PdfProgress? progress;

  final int photoCount;
  final String fileName;
  final SaveLocation location;

  /// A discrete choice (page size, orientation, compression) that is worth
  /// saving straight away.
  final ValueChanged<PdfSettings> onSettingsChanged;

  /// Slider movement: cheap, called on every frame of the drag.
  final ValueChanged<double> onMarginChanged;

  /// The drag ended, so the new margin can be written to the settings store.
  final VoidCallback onMarginChangeEnd;

  final VoidCallback onEditPassword;
  final VoidCallback onRemovePassword;
  final VoidCallback onCreate;

  /// Opens the dialog that changes the file name before it is saved.
  final VoidCallback onRename;
  final VoidCallback onAddPhotos;

  /// Only given on a phone, where the camera can actually be started.
  final VoidCallback? onTakePhoto;

  /// Turns video frames into pages. Hidden when not given.
  final VoidCallback? onAddVideo;

  /// A line shown while the PDF is being built, for a platform where the build
  /// ties up the window it runs in.
  final String? busyNote;

  /// True while picked photos are still being prepared for the list.
  final bool loading;

  /// The line shown with the loading bar, such as "Loading photo 2 of 5…".
  final String? loadingLabel;

  /// 0..1 for the loading bar; `null` when the total is not known yet.
  final double? loadingFraction;

  @override
  State<OutputPanel> createState() => _OutputPanelState();
}

class _OutputPanelState extends State<OutputPanel> {
  /// Closed by default: the settings are one tap away, not in the way.
  bool _expanded = false;

  /// A one-line summary of the settings shown in the header.
  String _summary() {
    final PdfSettings settings = widget.settings;
    final List<String> parts = <String>[
      settings.pageSize.label,
      if (settings.pageSize == PageSizeMode.fitImage) settings.imageFit.label,
      if (settings.pageSize != PageSizeMode.fitImage) ...<String>[
        settings.orientation.label,
        '${settings.marginMm.round()} mm margin',
        settings.imageFit.label,
      ],
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final PdfSettings settings = widget.settings;
    final String? password = widget.password;
    final bool building = widget.busy;
    final bool loading = widget.loading;
    final String? loadingLabel = widget.loadingLabel;
    final double? loadingFraction = widget.loadingFraction;
    // Loading photos blocks the same choices as a build, without claiming a
    // PDF is being made.
    final bool busy = building || loading;
    final PdfProgress? progress = widget.progress;
    final int photoCount = widget.photoCount;
    final String fileName = widget.fileName;
    final SaveLocation location = widget.location;
    final ValueChanged<PdfSettings> onSettingsChanged =
        widget.onSettingsChanged;
    final ValueChanged<double> onMarginChanged = widget.onMarginChanged;
    final VoidCallback onMarginChangeEnd = widget.onMarginChangeEnd;
    final VoidCallback onEditPassword = widget.onEditPassword;
    final VoidCallback onRemovePassword = widget.onRemovePassword;
    final VoidCallback onCreate = widget.onCreate;
    final VoidCallback onRename = widget.onRename;
    final VoidCallback onAddPhotos = widget.onAddPhotos;
    final VoidCallback? onTakePhoto = widget.onTakePhoto;
    final VoidCallback? onAddVideo = widget.onAddVideo;
    final String? busyNote = widget.busyNote;
    // With a page cut to the photo, the margin and orientation do nothing.
    final bool fixedPage = settings.pageSize != PageSizeMode.fitImage;
    final bool pageOptionsDisabled = !fixedPage || busy;

    final Widget settingsBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 14),
        Text(
          'How each page of the PDF looks.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        _Group(
          title: 'Page',
          theme: theme,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final PageSizeMode mode in PageSizeMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: settings.pageSize == mode,
                    onSelected: busy
                        ? null
                        : (bool selected) {
                            if (selected) {
                              onSettingsChanged(
                                settings.copyWith(pageSize: mode),
                              );
                            }
                          },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _Label('Orientation', theme: theme),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final PageOrientation orientation
                    in PageOrientation.values)
                  ChoiceChip(
                    label: Text(orientation.label),
                    selected: settings.orientation == orientation,
                    onSelected: pageOptionsDisabled
                        ? null
                        : (bool selected) {
                            if (selected) {
                              onSettingsChanged(
                                settings.copyWith(orientation: orientation),
                              );
                            }
                          },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _Label('Photo on the page', theme: theme),
            SegmentedButton<ImageFit>(
              showSelectedIcon: false,
              segments: <ButtonSegment<ImageFit>>[
                for (final ImageFit fit in ImageFit.values)
                  ButtonSegment<ImageFit>(value: fit, label: Text(fit.label)),
              ],
              selected: <ImageFit>{settings.imageFit},
              onSelectionChanged: pageOptionsDisabled
                  ? null
                  : (Set<ImageFit> selection) => onSettingsChanged(
                      settings.copyWith(imageFit: selection.first),
                    ),
            ),
            if (fixedPage && settings.imageFit.fillsPage)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _Hint(
                  'Fill crops the edges so the photo covers the page.',
                  theme: theme,
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Text('Margin', style: theme.textTheme.bodyMedium),
                const Spacer(),
                Text(
                  '${settings.marginMm.round()} mm',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.marginMm,
              max: 30,
              divisions: 30,
              label: '${settings.marginMm.round()} mm',
              onChanged: pageOptionsDisabled ? null : onMarginChanged,
              onChangeEnd: pageOptionsDisabled
                  ? null
                  : (double value) => onMarginChangeEnd(),
            ),
            if (!fixedPage)
              _Hint(
                'Pages match each photo, so the margin and orientation are not '
                'used.',
                theme: theme,
              ),
          ],
        ),
        _Group(
          title: 'File',
          theme: theme,
          children: <Widget>[
            _Label('Compression', theme: theme),
            SegmentedButton<CompressionLevel>(
              showSelectedIcon: false,
              segments: <ButtonSegment<CompressionLevel>>[
                for (final CompressionLevel level in CompressionLevel.values)
                  ButtonSegment<CompressionLevel>(
                    value: level,
                    label: Text(level.label),
                  ),
              ],
              selected: <CompressionLevel>{settings.compression},
              onSelectionChanged: busy
                  ? null
                  : (Set<CompressionLevel> selection) => onSettingsChanged(
                      settings.copyWith(compression: selection.first),
                    ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Icon(
                  password == null
                      ? Icons.lock_open_outlined
                      : Icons.lock_outline,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    password == null ? 'No password' : 'Password protected',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (password != null)
                  IconButton(
                    tooltip: 'Remove password',
                    visualDensity: VisualDensity.compact,
                    onPressed: busy ? null : onRemovePassword,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                TextButton(
                  onPressed: busy ? null : onEditPassword,
                  child: Text(password == null ? 'Add' : 'Change'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );

    // The header stays put and toggles the settings below it. It sits on a
    // soft tinted band so the whole card reads as one unit when closed.
    final Widget header = Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: InkWell(
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.tune,
                  size: 20,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text('Output', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 1),
                    Text(
                      _summary(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: _expanded ? 'Hide options' : 'Show options',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        _expanded ? 'Hide' : 'Options',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _expanded ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // When closed, the file line and the buttons sit directly under the
    // header with no rule between them. When open, the settings scroll under
    // this bar, so it gets a rule and a soft shadow.
    final Widget pinned = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: _expanded
            ? Border(top: BorderSide(color: scheme.outlineVariant))
            : null,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
        boxShadow: _expanded
            ? <BoxShadow>[
                BoxShadow(
                  color: scheme.shadow.withValues(alpha: 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, -4),
                ),
              ]
            : const <BoxShadow>[],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (photoCount > 0) ...<Widget>[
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
                      onTap: busy ? null : onRename,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                fileName,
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
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$photoCount page${photoCount == 1 ? '' : 's'}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _Hint(
              location.askEveryTime
                  ? 'You pick the folder when saving.'
                  : 'Saves to ${saveLocationLabel(location)}',
              theme: theme,
            ),
            const SizedBox(height: 12),
          ],
          if (loading) ...<Widget>[
            LinearProgressIndicator(
              value: loadingFraction,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 6),
            Text(
              loadingLabel ?? 'Loading photos…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (building && progress != null) ...<Widget>[
            LinearProgressIndicator(
              value: progress.fraction,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 6),
            Text(
              progress.label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (busyNote != null) ...<Widget>[
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.info_outline,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      busyNote,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: photoCount == 0 || busy ? null : onCreate,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(building ? 'Creating PDF…' : 'Create PDF'),
          ),
          const SizedBox(height: 8),
          if (onTakePhoto == null)
            OutlinedButton.icon(
              onPressed: busy ? null : onAddPhotos,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Add photos'),
            )
          else
            // Two secondary actions share one row, so the panel stays short.
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : onAddPhotos,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('Add photos'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : onTakePhoto,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Take photo'),
                  ),
                ),
              ],
            ),
          if (onAddVideo != null) ...<Widget>[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : onAddVideo,
              icon: const Icon(Icons.movie_outlined),
              label: const Text('Add video'),
            ),
          ],
        ],
      ),
    );

    final Widget settingsPane = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: settingsBlock,
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          if (!_expanded) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[header, pinned],
            );
          }

          // Only the settings scroll, so the two buttons stay in view however
          // many options are added — but a phone held sideways is shorter than
          // the buttons alone, and there the whole card scrolls instead of
          // overflowing.
          // Below this the buttons alone would not fit under the settings, so
          // the card has to scroll as a whole (a phone held sideways).
          const double roomForBoth = 300;
          final bool fits =
              !constraints.maxHeight.isFinite ||
              constraints.maxHeight >= roomForBoth;

          if (!fits) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[header, settingsPane, pinned],
              ),
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              header,
              Flexible(child: settingsPane),
              pinned,
            ],
          );
        },
      ),
    );
  }
}

/// One named part of the settings, with a rule above it.
class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.theme,
    required this.children,
  });

  final String title;
  final ThemeData theme;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 14),
        Text(
          title.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    );
  }
}

/// The small grey heading above each group of chips.
class _Label extends StatelessWidget {
  const _Label(this.text, {required this.theme});

  final String text;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// A grey line of explanation under a control.
class _Hint extends StatelessWidget {
  const _Hint(this.text, {required this.theme});

  final String text;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
