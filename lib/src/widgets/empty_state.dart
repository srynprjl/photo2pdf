import 'package:material_ui/material_ui.dart';

/// The first screen: nothing picked yet, and the two ways to start.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.onAddImages,
    this.onAddVideo,
    this.onTakePhoto,
    super.key,
  });

  final VoidCallback? onAddImages;

  /// Turns video frames into pages. Hidden when not given.
  final VoidCallback? onAddVideo;

  /// Null on desktop, where there is no camera to open.
  final VoidCallback? onTakePhoto;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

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
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Icon(
                  Icons.photo_library_outlined,
                  size: 48,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'No photos yet',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Add photos and each one becomes its own PDF page, in the '
                'order you choose. JPG, PNG, WebP, HEIC and more. A video can '
                'become pages too, one every few seconds.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: onAddImages,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add photos'),
              ),
              if (onAddVideo != null) ...<Widget>[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: onAddVideo,
                  icon: const Icon(Icons.movie_outlined),
                  label: const Text('Add video'),
                ),
              ],
              if (onTakePhoto != null) ...<Widget>[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: onTakePhoto,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take a photo'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
