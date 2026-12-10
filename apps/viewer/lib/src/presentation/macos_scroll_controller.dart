import 'package:flutter/widgets.dart';

class MacosScrollController extends ScrollController {
  MacosScrollController({required this.pointerScale});

  final double pointerScale;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _MacosScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
    pointerScale: pointerScale,
  );
}

class _MacosScrollPosition extends ScrollPositionWithSingleContext {
  _MacosScrollPosition({
    required super.physics,
    required super.context,
    required super.initialPixels,
    required super.keepScrollOffset,
    required super.oldPosition,
    required super.debugLabel,
    required this.pointerScale,
  });

  final double pointerScale;

  @override
  void pointerScroll(double delta) {
    super.pointerScroll(delta * pointerScale);
  }
}
