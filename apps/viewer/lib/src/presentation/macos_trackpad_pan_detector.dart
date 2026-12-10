import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class MacosTrackpadPanDetector extends StatelessWidget {
  const MacosTrackpadPanDetector({
    required this.child,
    this.onStart,
    this.onUpdate,
    this.onEnd,
    super.key,
  });

  final Widget child;
  final ValueChanged<ScaleStartDetails>? onStart;
  final ValueChanged<ScaleUpdateDetails>? onUpdate;
  final ValueChanged<ScaleEndDetails>? onEnd;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    gestures: {
      ScaleGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
            () => ScaleGestureRecognizer(
              supportedDevices: const {PointerDeviceKind.trackpad},
            ),
            (recognizer) => recognizer
              ..onStart = onStart
              ..onUpdate = onUpdate
              ..onEnd = onEnd,
          ),
    },
    child: child,
  );
}
