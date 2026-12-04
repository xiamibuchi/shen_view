import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:ffi';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Opt-in launch diagnostics. Native uptime and Dart Timeline clocks are aligned
/// on the same isolate using Darwin uptime, without a platform-channel wait.
class StartupTrace {
  static const compiled = bool.fromEnvironment('SHENVIEW_STARTUP_TRACE');
  static const _channel = MethodChannel('shenview/startup_trace');
  static bool _enabled = false;
  static int? _offset;
  static final _pending =
      <({String name, int time, Map<String, Object?> data})>[];
  static final _seen = <String>{};
  static String? _target;
  static bool _initialized = false;
  static final _raster = StartupFrameTracker();
  static bool _idleScheduled = false;
  static final presentationPhase = ValueNotifier<int>(1);
  // Optical protocol cells must remain opaque black/white in either theme.
  static const presentationZero = Color(0xFF000000);
  static const presentationOne = Color(0xFFFFFFFF);
  static int? get presentationNonce => compiled && _enabled
      ? int.tryParse(
          Platform.environment['SHENVIEW_PRESENT_NONCE'] ?? '',
          radix: 16,
        )
      : null;

  static void initialize() {
    if (!compiled) return;
    _initialized = true;
    if (!Platform.isMacOS ||
        Platform.environment['SHENVIEW_STARTUP_TRACE'] != '1') {
      _pending.clear();
      return;
    }
    try {
      final uptime = DynamicLibrary.process()
          .lookupFunction<Uint64 Function(Int32), int Function(int)>(
            'clock_gettime_nsec_np',
          );
      // CLOCK_UPTIME_RAW is 8 in Darwin's _time.h, matching DispatchTime's clock.
      uptime(8);
      final before = developer.Timeline.now;
      final nativeUs = uptime(8) ~/ 1000;
      final after = developer.Timeline.now;
      _offset = nativeUs - (before + after) ~/ 2;
      _enabled = true;
      for (final event in _pending) {
        _emit(event.name, event.time, event.data);
      }
      _pending.clear();
      mark('dart.clock_aligned', data: {'calibrationSpanUs': after - before});
      if (presentationNonce case final nonce?) {
        mark('probe.present.marker_ready', data: {'nonce': nonce});
      }
      WidgetsBinding.instance.addTimingsCallback(_frames);
      unawaited(
        WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
          (_) => mark('flutter.first_frame_notified'),
        ),
      );
    } on ArgumentError {
      _pending.clear();
    }
  }

  static void mark(String name, {Map<String, Object?> data = const {}}) {
    if (!compiled) return;
    final time = developer.Timeline.now;
    if (_enabled) {
      _emit(name, time, data);
    } else if (!_initialized && _pending.length < 64) {
      _pending.add((name: name, time: time, data: data));
    }
  }

  static void _emit(String name, int time, Map<String, Object?> data) {
    developer.Timeline.instantSync(
      'ShenView.$name',
      arguments: {'eventDartUs': time, ...data},
    );
    stdout.writeln(
      'SHENVIEW_TRACE ${jsonEncode({'name': name, 'source': 'dart', 'pid': pid, 'uptimeUs': time + _offset!, 'dartUs': time, ...data})}',
    );
  }

  static void selectTarget(String path) {
    if (!compiled || !_enabled || _target != null) return;
    _target = path;
    mark('image.target_selected', data: {'path': path});
    mark('probe.target', data: {'path': path});
  }

  static void targetMark(String name, String path) {
    if (!compiled || !_enabled || path != _target || !_seen.add(name)) return;
    mark(name);
  }

  static void imageBuilt(String path) {
    if (!compiled ||
        !_enabled ||
        path != _target ||
        _raster.imageFrameNumber != null) {
      return;
    }
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      // SVG/WebView callbacks can arrive outside the Flutter build. They do not
      // identify the frame that painted a static bitmap.
      targetMark('image.display_callback', path);
      return;
    }
    final frame =
        SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds;
    final number = PlatformDispatcher.instance.frameData.frameNumber;
    if (number < 0) return;
    _raster.imageFrameNumber = number;
    presentationPhase.value = 2;
    mark(
      'image.frame_built',
      data: {'frameStartUs': frame, 'frameNumber': number},
    );
  }

  static Future<void> _snapshot(String name) async {
    try {
      await _channel.invokeMethod<void>('snapshot', name);
    } on PlatformException {
      // Diagnostics must not interrupt image viewing.
    } on MissingPluginException {
      // Test runners may not install the macOS bridge.
    }
  }

  static void _frames(List<FrameTiming> timings) {
    for (final (name, timing) in _raster.markersFor(timings)) {
      _emit(name, timing.timestampInMicroseconds(FramePhase.rasterFinish), {
        'frameNumber': timing.frameNumber,
        'buildUs': timing.buildDuration.inMicroseconds,
        'rasterUs': timing.rasterDuration.inMicroseconds,
        'buildStartUs': timing.timestampInMicroseconds(FramePhase.buildStart),
        'vsyncStartUs': timing.timestampInMicroseconds(FramePhase.vsyncStart),
      });
      unawaited(_snapshot('$name.resources'));
      if (!_idleScheduled) {
        _idleScheduled = true;
        final seconds = int.tryParse(
          Platform.environment['SHENVIEW_STARTUP_IDLE_SECONDS'] ?? '',
        );
        if (seconds != null && seconds > 0 && seconds <= 600) {
          Timer(const Duration(seconds: 5), () async {
            await _snapshot('idle.begin');
            Timer(
              Duration(seconds: seconds),
              () => unawaited(_snapshot('idle.end')),
            );
          });
        }
      }
    }
  }
}

/// Frame reports can arrive in batches after newer frames have been built.
/// Match the engine's frame number rather than callback time or predicted vsync.
class StartupFrameTracker {
  int? imageFrameNumber;
  bool _firstFrame = false;
  bool _imageRasterized = false;

  Iterable<(String, FrameTiming)> markersFor(List<FrameTiming> timings) sync* {
    for (final timing in timings) {
      if (!_firstFrame) {
        _firstFrame = true;
        yield ('flutter.first_frame_rasterized', timing);
      }
      if (!_imageRasterized &&
          imageFrameNumber != null &&
          timing.frameNumber == imageFrameNumber) {
        _imageRasterized = true;
        yield ('image.first_frame_rasterized', timing);
      }
    }
  }
}
