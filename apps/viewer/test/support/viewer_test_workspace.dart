import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/archive_service.dart';

/// Optional reads can finish after their consumer is cancelled. Track the I/O
/// itself so teardown does not remove a file that is still open on Windows.
class SettledConfigStore extends AppConfigStore {
  SettledConfigStore({required super.filePath});

  final _pending = <Future<Object?>>{};

  Future<T> _track<T>(Future<T> operation) {
    late Future<T> tracked;
    tracked = operation.whenComplete(() => _pending.remove(tracked));
    _pending.add(tracked);
    return tracked;
  }

  @override
  Future<Map<String, dynamic>> read() => _track(super.read());

  @override
  Future<void> write(Map<String, dynamic> config) =>
      _track(super.write(config));

  @override
  Future<void> update(
    Map<String, dynamic> Function(Map<String, dynamic>) transform,
  ) => _track(super.update(transform));

  Future<void> settle() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }
}

Future<void> disposeViewerWorkspace(
  WidgetTester tester,
  Directory directory,
  SettledConfigStore config,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  var finished = false;
  Object? failure;
  StackTrace? failureStack;
  Future<void> cleanup() async {
    final cache = ArchiveDiskCache.forPolicy(
      ArchiveCachePolicy(
        directory: Directory(paths.join(directory.path, 'cache')),
      ),
    );
    await cache.idle;
    await config.settle();
    await directory.delete(recursive: true);
  }

  // Futures started in a widget test can complete in its fake-async zone.
  // Keep pumping while real I/O drains instead of blocking that zone.
  await tester.runAsync(() async {
    unawaited(
      cleanup().then(
        (_) => finished = true,
        onError: (Object error, StackTrace stack) {
          failure = error;
          failureStack = stack;
          finished = true;
        },
      ),
    );
  });
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!finished && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(
    finished,
    isTrue,
    reason: 'Workspace cleanup did not finish: ${directory.path}',
  );
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
}
