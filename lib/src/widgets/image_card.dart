import 'package:material_ui/material_ui.dart';

import '../models/selected_image.dart';

/// One row in the image list: page number, thumbnail, details, rotate, remove
/// and drag handle.
class ImageCard extends StatelessWidget {
  const ImageCard({
    required this.image,
    required this.position,
    this.onRemove,
    this.onRotate,
    super.key,
  });

  final SelectedImage image;

  /// 1-based page position shown to the user.
  final int position;

  final VoidCallback? onRemove;

  /// Turns the photo a quarter turn, so a sideways shot can be fixed without
  /// another app.
  final VoidCallback? onRotate;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    // Each row paints on its own layer, so a scroll or a drag does not
    // repaint the thumbnails around it.
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: <Widget>[
                _Thumbnail(image: image, position: position),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        image.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${image.dimensionsLabel} px · ${image.sizeLabel} · '
                        'page $position',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Rotate',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRotate,
                  icon: const Icon(Icons.rotate_right, size: 20),
                ),
                IconButton(
                  tooltip: 'Remove',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                  icon: const Icon(Icons.close, size: 20),
                ),
                Tooltip(
                  message: 'Drag to reorder',
                  child: ReorderableDragStartListener(
                    index: position - 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      child: Icon(
                        Icons.drag_indicator,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The photo, kept whole, with its page number in the corner.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.image, required this.position});

  final SelectedImage image;
  final int position;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 60,
            height: 60,
            color: scheme.surfaceContainerHighest,
            child: Image.memory(
              image.bytes,
              // Shown whole: the thumbnail is the photo, not a crop of it.
              fit: BoxFit.contain,
              cacheWidth: 180,
              // A 60 px thumbnail does not need a costly filter.
              filterQuality: FilterQuality.low,
              gaplessPlayback: true,
              errorBuilder:
                  (BuildContext context, Object error, StackTrace? stackTrace) {
                    return Icon(
                      Icons.broken_image_outlined,
                      color: scheme.onSurfaceVariant,
                    );
                  },
            ),
          ),
        ),
        Positioned(
          left: -4,
          top: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$position',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSecondaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
