import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme/app_styles.dart';
import 'theme/app_theme.dart';
import 'theme/app_tokens.dart';

class ImageMagnifier extends StatefulWidget {
  const ImageMagnifier({
    required this.magnification,
    required this.child,
    super.key,
  });

  final int? magnification;
  final Widget child;

  @override
  State<ImageMagnifier> createState() => _ImageMagnifierState();
}

class _ImageMagnifierState extends State<ImageMagnifier> {
  Offset? _pointer;

  void _track(Offset? pointer) {
    if (_pointer == pointer) return;
    if (widget.magnification == null) {
      _pointer = pointer;
    } else {
      setState(() => _pointer = pointer);
    }
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (event) => _track(event.localPosition),
    onHover: (event) => _track(event.localPosition),
    onExit: (_) => _track(null),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.magnification case final int scale when _pointer != null)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _lens(context, constraints.biggest, _pointer!, scale),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _lens(BuildContext context, Size canvas, Offset pointer, int scale) {
    if (!(Offset.zero & canvas).contains(pointer)) {
      return const SizedBox.shrink();
    }
    const margin = 8.0;
    const gap = 16.0;
    final side = math.min(192.0, canvas.shortestSide - margin * 2);
    if (side < 32) return const SizedBox.shrink();
    double position(double point, double extent) {
      final preferAfter = point + gap + side <= extent - margin;
      final start = preferAfter ? point + gap : point - gap - side;
      return start.clamp(margin, extent - side - margin);
    }

    final origin = Offset(
      position(pointer.dx, canvas.width),
      position(pointer.dy, canvas.height),
    );
    final size = Size.square(side);
    final tokens = ViewerThemeTokens.of(context);
    return Stack(
      children: [
        Positioned(
          left: origin.dx,
          top: origin.dy,
          child: RawMagnifier(
            size: size,
            magnificationScale: scale.toDouble(),
            focalPointOffset: pointer - size.center(origin),
            decoration: MagnifierDecoration(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.containerRadius),
                side: BorderSide(color: tokens.borderStrong),
              ),
            ),
            child: Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.navigationSurface,
                    borderRadius: BorderRadius.circular(
                      AppTokens.controlRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      '$scale×',
                      style: AppTextStyles.finePrint.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
