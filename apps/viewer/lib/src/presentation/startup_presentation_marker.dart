import 'package:flutter/widgets.dart';

import '../application/startup_trace.dart';

/// Diagnostic pixels share the image's Flutter frame; the external desktop
/// observer verifies the run nonce and phase without reading back GPU textures.
class StartupPresentationMarker extends StatelessWidget {
  const StartupPresentationMarker({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final nonce = StartupTrace.presentationNonce;
    if (nonce == null) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 8,
          top: 8,
          child: IgnorePointer(
            child: CustomPaint(
              size: const Size(64, 8),
              painter: _MarkerPainter(nonce),
            ),
          ),
        ),
      ],
    );
  }
}

int startupMarkerWord(int nonce, int phase) {
  final word = 0xd35a000000000000 | (nonce << 16) | (phase << 8);
  var crc = 0xa7;
  for (var shift = 8; shift < 64; shift += 8) {
    crc ^= (word >> shift) & 255;
  }
  return word | crc;
}

class _MarkerPainter extends CustomPainter {
  _MarkerPainter(this.nonce) : super(repaint: StartupTrace.presentationPhase);
  final int nonce;

  @override
  void paint(Canvas canvas, Size size) {
    final word = startupMarkerWord(nonce, StartupTrace.presentationPhase.value);
    final paint = Paint()..isAntiAlias = false;
    for (var bit = 0; bit < 64; bit++) {
      paint.color = (word >> (63 - bit)) & 1 == 1
          ? StartupTrace.presentationOne
          : StartupTrace.presentationZero;
      canvas.drawRect(Rect.fromLTWH(bit.toDouble(), 0, 1, 8), paint);
    }
  }

  @override
  bool shouldRepaint(_MarkerPainter oldDelegate) => nonce != oldDelegate.nonce;
}
