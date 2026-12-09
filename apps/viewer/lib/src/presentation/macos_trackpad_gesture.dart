import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class MacosTrackpadGesture {
  MacosTrackpadGesture(this.pointer);

  final int pointer;
  Offset pan = Offset.zero;
  double rotation = 0;
  bool _pinched = false;
  bool _twisted = false;

  void update(PointerPanZoomUpdateEvent event) {
    // The gesture is measured in window axes, regardless of the widget origin.
    pan = event.pan;
    rotation = event.rotation;
    _pinched |= (event.scale - 1).abs() > 0.04;
    _twisted |= rotation.abs() > 0.12;
  }

  bool get isRotation => !_pinched && _twisted;

  int? swipeDirection(Axis axis, {required double threshold}) {
    if (_pinched || _twisted) return null;
    final along = axis == Axis.horizontal ? pan.dx : pan.dy;
    final across = axis == Axis.horizontal ? pan.dy : pan.dx;
    if (along.abs() < threshold || along.abs() <= across.abs() * 1.5) {
      return null;
    }
    return along < 0 ? 1 : -1;
  }
}

class MacosBrowseScrollPhysics extends ScrollPhysics {
  const MacosBrowseScrollPhysics({super.parent});

  @override
  MacosBrowseScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      MacosBrowseScrollPhysics(parent: buildParent(ancestor));

  // Keep the drag one-to-one and limit the coast after the fingers lift.
  @override
  double get maxFlingVelocity => 1500;
}
