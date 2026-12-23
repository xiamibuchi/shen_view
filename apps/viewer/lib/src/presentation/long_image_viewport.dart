import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../application/decode_scheduler.dart';
import '../application/image_resource_service.dart';
import '../application/color_picker_controller.dart';
import '../domain/image_entry.dart';
import '../domain/image_resource_key.dart';
import 'components/app_image_error.dart';
import 'zoom_resource_image.dart';
import 'color_picker_target.dart';

class LongImageViewport extends StatefulWidget {
  const LongImageViewport({
    required this.entry,
    required this.resources,
    required this.sourceSize,
    required this.viewport,
    required this.baseWidth,
    required this.controller,
    this.onDisplayed,
    this.quarterTurns = 0,
    this.flipHorizontal = false,
    this.sampleKind = ColorSampleKind.srgb,
    super.key,
  });

  final ImageEntry entry;
  final ImageResourceService resources;
  final Size sourceSize;
  final Size viewport;
  final double baseWidth;
  final TransformationController controller;
  final VoidCallback? onDisplayed;
  final int quarterTurns;
  final bool flipHorizontal;
  final ColorSampleKind sampleKind;

  @override
  State<LongImageViewport> createState() => _LongImageViewportState();
}

class _LongImageViewportState extends State<LongImageViewport> {
  Rect _visibleSourceRect(Matrix4 matrix, Size content, double fit) {
    final scale = matrix.getMaxScaleOnAxis();
    final translation = matrix.getTranslation();
    Offset toSource(Offset point) {
      final x = (point.dx - translation.x) / scale;
      final y = (point.dy - translation.y) / scale;
      final original = switch (widget.quarterTurns % 4) {
        1 => Offset(y, content.height - x),
        2 => Offset(content.width - x, content.height - y),
        3 => Offset(content.width - y, x),
        _ => Offset(x, y),
      };
      return Offset(
            widget.flipHorizontal ? content.width - original.dx : original.dx,
            original.dy,
          ) /
          fit;
    }

    return Rect.fromPoints(
      toSource(Offset.zero),
      toSource(widget.viewport.bottomRight(Offset.zero)),
    ).intersect(Offset.zero & widget.sourceSize);
  }

  @override
  Widget build(BuildContext context) {
    final fit = widget.baseWidth / widget.sourceSize.width;
    final contentSize = widget.sourceSize * fit;
    return SizedBox(
      width: contentSize.width,
      height: contentSize.height,
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final matrix = widget.controller.value;
          final visible = _visibleSourceRect(matrix, contentSize, fit);
          if (visible.isEmpty) return const SizedBox();
          final pixelScale =
              fit *
              matrix.getMaxScaleOnAxis() *
              MediaQuery.devicePixelRatioOf(context);
          // Grow source regions at overview scales so fitting a huge image
          // never schedules hundreds of tiny decodes.
          var side = widget.resources.detailTileSize;
          while (side * pixelScale < 256 &&
              side < widget.sourceSize.longestSide) {
            side *= 2;
          }
          final regions = <ImageRegion>[];
          for (
            var top = visible.top ~/ side * side;
            top < visible.bottom;
            top += side
          ) {
            for (
              var left = visible.left ~/ side * side;
              left < visible.right;
              left += side
            ) {
              regions.add(
                ImageRegion(
                  left: left,
                  top: top,
                  width: math.min(side, widget.sourceSize.width.round() - left),
                  height: math.min(
                    side,
                    widget.sourceSize.height.round() - top,
                  ),
                ),
              );
            }
          }
          // The center is useful first when the view has just changed.
          final center = visible.center;
          double distance(ImageRegion region) =>
              (Offset(
                        region.left + region.width / 2,
                        region.top + region.height / 2,
                      ) -
                      center)
                  .distanceSquared;
          regions.sort((a, b) => distance(a).compareTo(distance(b)));
          final children = [
            for (final region in regions)
              Positioned(
                key: ValueKey((widget.entry.id, region)),
                left: region.left * fit,
                top: region.top * fit,
                width: region.width * fit,
                height: region.height * fit,
                child: _LongImageTile(
                  entry: widget.entry,
                  onDisplayed: widget.onDisplayed,
                  resources: widget.resources,
                  region: region,
                  controller: widget.controller,
                  sampleKind: widget.sampleKind,
                ),
              ),
          ];
          return Stack(children: children);
        },
      ),
    );
  }
}

class _LongImageTile extends StatelessWidget {
  const _LongImageTile({
    required this.entry,
    this.onDisplayed,
    required this.resources,
    required this.region,
    required this.sampleKind,
    required this.controller,
  });
  final ImageEntry entry;
  final ImageResourceService resources;
  final VoidCallback? onDisplayed;
  final ImageRegion region;
  final ColorSampleKind sampleKind;
  final TransformationController controller;

  @override
  Widget build(BuildContext context) => ColorPickerTarget(
    id: entry.id,
    name: entry.name,
    kind: sampleKind,
    region: region,
    child: ZoomResourceImage(
      key: ValueKey(resources.version(entry)),
      transform: controller,
      sourceSize: Size(region.width.toDouble(), region.height.toDouble()),
      resources: resources,
      entry: entry,
      fullResolution: ColorPickerScope.of(context)?.active == true,
      region: region,
      priority: DecodePriority.visible,
      fit: BoxFit.fill,
      frameBuilder: (context, child, frame, synchronous) {
        if (frame != null || synchronous) onDisplayed?.call();
        return child;
      },
      errorBuilder: (context, error, stack) => const AppImagePlaceholder(),
    ),
  );
}
