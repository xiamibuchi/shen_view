import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/animation_playback_controller.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/indexed_animation_codec.dart';
import 'package:shen_view/src/application/image_resource_service.dart';
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/application/metadata_service.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/animated_image_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('first frame failure shows the provided still cover', (
    tester,
  ) async {
    final resources = _FailingAnimationResources();
    addTearDown(resources.dispose);
    final file = File('testdata/formats/format_static.jpg');
    final errors = <Object>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AnimatedImageView(
          file: file,
          entry: ImageEntry(
            file: file,
            format: ImageFormat.jpeg,
            width: null,
            height: null,
            byteLength: file.lengthSync(),
            modifiedAt: file.lastModifiedSync(),
          ),
          resources: resources,
          playing: true,
          fit: BoxFit.contain,
          onError: errors.add,
          stillFallback: (_) => const Text('Still cover'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Still cover'), findsOneWidget);
    expect(errors, [isA<ImageResourceUnavailable>()]);
    await tester.pumpWidget(const SizedBox());
  });

  test('JPG aliases resolve animation codecs by file content', () async {
    final directory = Directory.systemTemp.createTempSync('animation-jpg');
    addTearDown(() => directory.deleteSync(recursive: true));
    final resources = ImageResourceService();
    addTearDown(resources.dispose);
    for (final extension in ['gif', 'webp', 'apng', 'jpg']) {
      final file = File(
        extension == 'jpg'
            ? 'testdata/formats/format_static.jpg'
            : 'testdata/formats/format_animated.$extension',
      ).copySync('${directory.path}/$extension.jpg');
      final stat = file.statSync();
      final entry = ImageEntry(
        file: file,
        format: ImageFormat.jpeg,
        width: null,
        height: null,
        byteLength: stat.size,
        modifiedAt: stat.modified,
      );
      final metadata = await resources.metadata(entry);
      if (extension == 'jpg') {
        expect(resources.isAnimated(entry), isFalse);
        expect(metadata.detectedFormat, ImageFormat.jpeg);
        continue;
      }
      expect(resources.isAnimated(entry), isTrue, reason: extension);
      final codec = await resources.animationCodec(
        entry,
        targetWidth: 128,
        targetHeight: 128,
        request: DecodeRequest(),
      );
      try {
        expect(codec.frameCount, metadata.animation!.frameCount);
        expect(codec.frameCount, greaterThan(1), reason: extension);
        for (var i = 0; i < 2; i++) {
          final frame = await codec.getNextFrame();
          expect(frame.image.width, greaterThan(0));
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  });

  test('header timelines cover GIF, WebP and APNG without pixel decoding', () {
    for (final extension in ['gif', 'webp', 'apng']) {
      final timeline = AnimationTimeline.parse(
        File('testdata/formats/format_animated.$extension').readAsBytesSync(),
      );
      expect(timeline, isNotNull, reason: extension);
      expect(timeline!.durations.length, greaterThan(1));
      expect(timeline.durationMs, timeline.durations.reduce((a, b) => a + b));
      for (var i = 0; i < timeline.starts.length; i++) {
        expect(timeline.frameAt(timeline.starts[i]), i);
      }
      expect(
        timeline.frameAt(timeline.durationMs),
        timeline.durations.length - 1,
      );
    }
    final varying = AnimationTimeline([100, 400, 200]);
    expect(varying.frameAt(499), 1);
    expect(varying.frameAt(500), 2);
  });

  test(
    'animation settings survive save, copy and invalid stored values',
    () async {
      final dir = Directory.systemTemp.createTempSync('animation-settings');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = AppConfigStore(filePath: '${dir.path}/settings.json');
      final settings = const ViewerSettings().copyWith(
        animationAutoPlay: false,
        animationLoopMode: AnimationLoopMode.once,
        animationSpeed: 0.5,
        animationControlsMode: AnimationControlsMode.always,
      );
      await settings.save(store: store);
      expect(await ViewerSettings.load(store: store), settings);
      expect(
        (await ViewerSettings.load(store: store)).hashCode,
        settings.hashCode,
      );
      await store.write({
        'settings': {
          'animationLoopMode': 'invalid',
          'animationSpeed': 'fast',
          'animationControlsMode': 'invalid',
        },
      });
      final defaults = await ViewerSettings.load(store: store);
      expect(defaults.animationAutoPlay, isTrue);
      expect(defaults.animationLoopMode, AnimationLoopMode.file);
      expect(defaults.animationSpeed, 1.0);
      expect(defaults.animationControlsMode, AnimationControlsMode.autoHide);
      for (final value in [0, -1, 3.0, null, '0.5']) {
        await store.write({
          'settings': {'animationSpeed': value},
        });
        expect((await ViewerSettings.load(store: store)).animationSpeed, 1.0);
      }
    },
  );

  testWidgets('pause, steps, seek and resume preserve the selected frame', (
    tester,
  ) async {
    final c = await _controller(tester, autoPlay: false);
    expect(c.frame, 0);
    c.step(1);
    await tester.pump();
    expect(c.frame, 1);
    expect(c.playing, isFalse);
    c.step(-1);
    await tester.pump();
    expect(c.frame, 0);
    c.beginSeek();
    c.seekTime(550);
    await tester.pump();
    c.endSeek();
    expect(c.frame, 2);
    expect(c.playing, isFalse);
    c.setPlaying(true);
    c.beginSeek();
    c.seekTime(150);
    await tester.pump();
    c.endSeek();
    expect(c.frame, 1);
    expect(c.playing, isTrue);
    c.setPlaying(false);
    await tester.pump(const Duration(seconds: 2));
    expect(c.frame, 1);
  });

  testWidgets(
    'file loop count includes the initial play and holds the last frame',
    (tester) async {
      final c = await _controller(tester, totalPlays: 2);
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(c.frame, 1);
        await tester.pump(const Duration(milliseconds: 400));
        expect(c.frame, 2);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(c.playing, isFalse);
      expect(c.frame, 2);
      expect(c.positionMs, 700);
      c.toggle();
      await tester.pump();
      expect(c.frame, 0);
      expect(c.playing, isTrue);
      c.setPlaying(false);
    },
  );

  testWidgets(
    'speed scales unequal durations; minimize suspends without changing intent',
    (tester) async {
      final c = await _controller(tester, autoPlay: false);
      c.setSpeed(2);
      c.setPlaying(true);
      await tester.pump(const Duration(milliseconds: 49));
      expect(c.frame, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(c.frame, 1);
      c.setSuspended(true);
      await tester.pump(const Duration(seconds: 5));
      expect(c.frame, 1);
      expect(c.playing, isTrue);
      c.setSuspended(false);
      await tester.pump(const Duration(milliseconds: 200));
      expect(c.frame, 2);
      c.setPlaying(false);
      c.setSuspended(true);
      c.setSuspended(false);
      expect(c.playing, isFalse);
    },
  );

  testWidgets(
    'rapid seeks coalesce even when the last requested frame was decoded but discarded',
    (tester) async {
      final gate = Completer<void>();
      var calls = 0;
      final c = await _controller(
        tester,
        autoPlay: false,
        beforeFrame: () async {
          calls++;
          if (calls == 2) await gate.future;
        },
      );
      c.beginSeek();
      c.seekFrame(2);
      c.seekFrame(1);
      gate.complete();
      await tester.pump();
      expect(c.frame, 1);
      expect(c.error, isNull);
      c.endSeek();
      expect(c.playing, isFalse);
      expect(calls, lessThan(6));
    },
  );

  testWidgets('real-time suspension survives an in-flight frame decode', (
    tester,
  ) async {
    final gate = Completer<void>();
    var calls = 0;
    final c = await _controller(
      tester,
      realtime: true,
      beforeFrame: () async {
        if (++calls == 2) await gate.future;
      },
    );
    c.seekFrame(1);
    c.setSuspended(true);
    final paused = c.positionMs;
    gate.complete();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(c.frame, 1);
    expect(c.positionMs, paused);
    expect(c.playing, isTrue);
    c.setSuspended(false);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    expect(c.positionMs, greaterThan(paused));
    c.setPlaying(false);
  });

  testWidgets('disposing during decode releases late images and codec', (
    tester,
  ) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(2, 2);
    picture.dispose();
    final gate = Completer<void>();
    final codec = _Codec(image, () => gate.future);
    final c = AnimationPlaybackController(
      openCodec: () async => codec,
      timeline: AnimationTimeline([100, 400, 200]),
    );
    final loading = c.initialize();
    await tester.pump();
    c.dispose();
    gate.complete();
    await loading;
    expect(codec.disposed, isTrue);
    image.dispose();
  });

  testWidgets(
    'resolution changes keep the frame, pause state and old pixels until ready',
    (tester) async {
      ui.Image makeImage(int size) {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(size, size);
        picture.dispose();
        return image;
      }

      final small = makeImage(2);
      final large = makeImage(4);
      var useLarge = false;
      final gate = Completer<void>();
      final c = AnimationPlaybackController(
        timeline: AnimationTimeline([100, 400, 200]),
        autoPlay: false,
        openCodec: () async {
          if (useLarge) await gate.future;
          return _Codec(useLarge ? large : small, null);
        },
      );
      await c.initialize();
      c.step(1);
      await tester.pump();
      useLarge = true;
      c.refreshResolution();
      expect(c.image!.width, 2);
      gate.complete();
      await tester.pump();
      expect(c.image!.width, 4);
      expect(c.frame, 1);
      expect(c.playing, isFalse);
      c.dispose();
      small.dispose();
      large.dispose();
    },
  );
}

Future<AnimationPlaybackController> _controller(
  WidgetTester tester, {
  bool autoPlay = true,
  int totalPlays = 0,
  bool realtime = false,
  Future<void> Function()? beforeFrame,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(2, 2);
  picture.dispose();
  final c = AnimationPlaybackController(
    openCodec: () async => _Codec(image, beforeFrame, realtime: realtime),
    timeline: AnimationTimeline([100, 400, 200], totalPlays: totalPlays),
    autoPlay: autoPlay,
  );
  addTearDown(() {
    c.dispose();
    image.dispose();
  });
  await c.initialize();
  return c;
}

class _Codec implements ui.Codec, MediaPlaybackCodec {
  _Codec(this.image, this.beforeFrame, {this.realtime = false});
  @override
  final bool realtime;
  @override
  int get audioTrackCount => 0;
  @override
  Object? get audioError => null;
  @override
  void synchronizePlayback({
    required int positionMs,
    required double speed,
    required bool playing,
    required bool muted,
    required int audioTrack,
  }) {}
  final ui.Image image;
  final Future<void> Function()? beforeFrame;
  bool disposed = false;
  @override
  int get frameCount => 3;
  @override
  int get repetitionCount => -1;
  @override
  void dispose() => disposed = true;
  @override
  Future<ui.FrameInfo> getNextFrame() async {
    await beforeFrame?.call();
    return _Frame(image.clone());
  }
}

class _Frame implements ui.FrameInfo {
  _Frame(this.image);
  @override
  final ui.Image image;
  @override
  Duration get duration => const Duration(milliseconds: 100);
}

class _FailingAnimationResources extends ImageResourceService {
  @override
  ImageMetadata? cachedMetadata(ImageEntry entry) => const ImageMetadata(
    width: 512,
    height: 270,
    values: {},
    animation: ImageAnimationMetadata(frameCount: 2, durationsMs: [100, 100]),
  );

  @override
  Future<ui.Codec> animationCodec(
    ImageEntry entry, {
    int? targetWidth,
    int? targetHeight,
    required DecodeRequest request,
  }) async => throw ImageResourceUnavailable();
}
