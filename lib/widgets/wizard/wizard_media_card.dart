import 'package:flutter/material.dart';

class WizardMediaCard extends StatelessWidget {
  final String assetPath;
  final String altText;
  final String? caption;
  final double? maxHeight;
  final bool enableZoom;

  const WizardMediaCard({
    super.key,
    required this.assetPath,
    required this.altText,
    this.caption,
    this.maxHeight,
    this.enableZoom = true,
  });

  void _openLightbox(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1020, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        caption ?? altText,
                        style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close preview',
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: InteractiveViewer(
                  minScale: 1.0,
                  maxScale: 3.0,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Image.asset(
                      assetPath,
                      fit: BoxFit.contain,
                      semanticLabel: altText,
                      errorBuilder: (context, error, stackTrace) =>
                          _FallbackPreview(altText: altText),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    Widget image = Image.asset(
      assetPath,
      fit: BoxFit.contain,
      semanticLabel: altText,
      errorBuilder: (context, error, stackTrace) =>
          _FallbackPreview(altText: altText),
    );

    if (maxHeight != null) {
      image = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight!),
        child: image,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            alignment: Alignment.topRight,
            children: [
              InkWell(
                onTap: enableZoom ? () => _openLightbox(context) : null,
                child: Center(child: image),
              ),
              if (enableZoom)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.54),
                    borderRadius: BorderRadius.circular(6),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _openLightbox(context),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Icon(
                          Icons.zoom_in,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (caption != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLowest,
                border: Border(
                  top: BorderSide(color: colorScheme.outlineVariant),
                ),
              ),
              child: Text(
                caption!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FallbackPreview extends StatelessWidget {
  final String altText;

  const _FallbackPreview({required this.altText});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              altText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
