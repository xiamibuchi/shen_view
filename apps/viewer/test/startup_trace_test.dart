import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/startup_trace.dart';

FrameTiming frame(int start, int number) => FrameTiming(
  vsyncStart: start - 100,
  buildStart: start,
  buildFinish: start + 200,
  rasterStart: start + 250,
  rasterFinish: start + 400,
  rasterFinishWallTime: 1000000 + start + 400,
  frameNumber: number,
);

void main() {
  test(
    'delayed frame batches identify the image frame, not an earlier frame',
    () {
      final tracker = StartupFrameTracker()..imageFrameNumber = 2;
      final markers = tracker.markersFor([
        frame(1000, 1),
        frame(2000, 2),
        frame(3000, 3),
      ]).toList();
      expect(markers.map((event) => event.$1), [
        'flutter.first_frame_rasterized',
        'image.first_frame_rasterized',
      ]);
      expect(markers.last.$2.frameNumber, 2);
      expect(
        markers.last.$2.timestampInMicroseconds(FramePhase.rasterFinish),
        2400,
      );
      expect(tracker.markersFor([frame(2000, 2), frame(4000, 4)]), isEmpty);
    },
  );

  test('an unrelated frame cannot satisfy a missing image raster report', () {
    final tracker = StartupFrameTracker();
    expect(
      tracker.markersFor([frame(1000, 1)]).single.$1,
      'flutter.first_frame_rasterized',
    );
    tracker.imageFrameNumber = 2;
    expect(tracker.markersFor([frame(3000, 3)]), isEmpty);
    expect(
      tracker.markersFor([frame(2000, 2)]).single.$1,
      'image.first_frame_rasterized',
    );
  });

  test(
    'predicted vsync and frame report clocks do not affect frame identity',
    () {
      final tracker = StartupFrameTracker()..imageFrameNumber = 2;
      final markers = tracker.markersFor([
        frame(1000, 1),
        frame(300000, 2),
      ]).toList();
      expect(markers.last.$1, 'image.first_frame_rasterized');
      expect(markers.last.$2.frameNumber, 2);
    },
  );

  test('the target image can belong to the first Flutter frame', () {
    final tracker = StartupFrameTracker()..imageFrameNumber = 1;
    final markers = tracker.markersFor([frame(1000, 1)]).toList();
    expect(markers, hasLength(2));
    expect(markers.first.$2.frameNumber, markers.last.$2.frameNumber);
  });
}
