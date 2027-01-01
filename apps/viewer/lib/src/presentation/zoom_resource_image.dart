import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../application/decode_scheduler.dart';
import '../application/image_resource_service.dart';
import '../domain/image_entry.dart';
import '../domain/image_resource_key.dart';
import 'resource_image.dart';

/// Requests image detail at the actual draw size, including desktop DPI and zoom.
/// Keep the existing frame during refinement and coalesce continuous gestures.
class ZoomResourceImage extends StatefulWidget {
  const ZoomResourceImage({
    required this.resources,
    required this.entry,
    required this.transform,
    required this.sourceSize,
    required this.fit,
    required this.errorBuilder,
    this.frameBuilder,
    this.fullResolution = false,
    this.region,
    this.priority = DecodePriority.foreground,
    super.key,
  });
  final ImageResourceService resources;
  final ImageEntry entry;
  final TransformationController transform;
  final Size? sourceSize;
  final BoxFit fit;
  final ImageErrorWidgetBuilder errorBuilder;
  final ImageFrameBuilder? frameBuilder;
  final bool fullResolution;
  final ImageRegion? region;
  final DecodePriority priority;

  @override
  State<ZoomResourceImage> createState() => _ZoomResourceImageState();
}

class _ZoomResourceImageState extends State<ZoomResourceImage> {
  Timer? _timer;
  Size? _requested;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: widget.transform,
      builder: (context, _) {
        final source = widget.sourceSize;
        final box = Size(constraints.maxWidth, constraints.maxHeight);
        final bounded = box.width.isFinite && box.height.isFinite;
        final drawn = bounded && source != null
            ? applyBoxFit(widget.fit, source, box).destination
            : box;
        final scale =
            MediaQuery.devicePixelRatioOf(context) *
            widget.transform.value.getMaxScaleOnAxis();
        final wanted = source == null || !bounded || widget.fullResolution
            ? source
            : Size(
                math.min(source.width, drawn.width * scale).ceilToDouble(),
                math.min(source.height, drawn.height * scale).ceilToDouble(),
              );
        if (_requested == null || widget.fullResolution) {
          _timer?.cancel();
          _timer = null;
          _requested = wanted;
        } else if (wanted != null &&
            (wanted.width > _requested!.width ||
                wanted.height > _requested!.height)) {
          // Schedule a rebuild with the latest layout and transform, which
          // may have changed between the last frame and the timer firing.
          _timer ??= Timer(const Duration(milliseconds: 160), () {
            if (mounted) setState(() {});
          });
          if (!_timer!.isActive) {
            _timer = null;
            _requested = wanted;
          }
        } else {
          _timer?.cancel();
          _timer = null;
        }
        return ResourceImage(
          resources: widget.resources,
          entry: widget.entry,
          region: widget.region,
          priority: widget.priority,
          fit: widget.fit,
          targetWidth: _requested?.width.toInt(),
          targetHeight: _requested?.height.toInt(),
          frameBuilder: widget.frameBuilder,
          errorBuilder: widget.errorBuilder,
        );
      },
    ),
  );
}
