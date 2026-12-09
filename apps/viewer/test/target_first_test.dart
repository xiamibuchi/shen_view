@Tags(['platform'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/viewer_controller.dart';
import 'package:shen_view/src/domain/folder_index_result.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';

import 'support/delayed_folder_index.dart';

FolderIndexResult result(List<ImageEntry> images) => FolderIndexResult(
  images: images,
  containers: const [],
  childFolders: const [],
  truncated: false,
  scannedDirectoryCount: 1,
);

ImageEntry entry(String path, {int bytes = 10}) => ImageEntry(
  file: File(path),
  format: ImageFormat.png,
  width: null,
  height: null,
  byteLength: bytes,
  modifiedAt: DateTime(2026),
);

Future<void> scanStarted(DelayedIndex index, int count) async {
  while (index.calls.length < count) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Directory root;
  late DelayedIndex index;
  late ViewerController viewer;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('target-first-');
    index = DelayedIndex();
    viewer = ViewerController(
      indexService: index,
      configStore: AppConfigStore(
        filePath: paths.join(root.path, 'settings.json'),
      ),
    );
    viewer.recentOpenEnabled = false;
  });
  tearDown(() async {
    await viewer.flushPersistence();
    viewer.dispose();
    await root.delete(recursive: true);
  });

  test(
    'target is available before the scan and reused when sorted list arrives',
    () async {
      final target = entry(paths.join(root.path, '2.png'));
      final opening = viewer.openFolder(
        root.path,
        preferredFilePath: target.id,
        initialEntry: target,
      );
      expect(viewer.currentEntry, same(target));
      expect(viewer.navigationPending, isTrue);
      viewer.move(1);
      expect(viewer.currentEntry, same(target));
      await scanStarted(index, 1);
      index.calls.single.complete(
        result([entry(target.id), entry(paths.join(root.path, '1.png'))]),
      );
      await opening;
      expect(viewer.currentEntry, same(target));
      expect(viewer.currentIndex, 1);
      expect(viewer.navigationPending, isFalse);
    },
  );

  test(
    'deferred folder demand shares one scan and reuses its result',
    () async {
      final first = entry(paths.join(root.path, '1.png'));
      final second = entry(paths.join(root.path, '2.png'));
      Future<void> open(ImageEntry target) => viewer.openFolder(
        root.path,
        preferredFilePath: target.id,
        initialEntry: target,
        deferScan: true,
      );

      await open(first);
      expect(viewer.currentEntry, same(first));
      expect(viewer.isIndexing, isFalse);
      expect(index.calls, isEmpty);
      final scan = viewer.loadFolderNavigation();
      expect(viewer.loadFolderNavigation(), same(scan));
      final tree = viewer.listNavigationDirectory(root.path);
      await scanStarted(index, 1);
      index.calls.single.complete(result([first, second]));
      await scan;
      expect((await tree).images, hasLength(2));
      expect(index.calls, hasLength(1));

      final changed = entry(second.id, bytes: 20);
      await open(changed);
      await viewer.loadFolderNavigation();
      expect(viewer.currentEntry, same(changed));
      expect(viewer.entries, hasLength(2));
      expect(index.calls, hasLength(1));
    },
  );

  test(
    'changed file version is replaced rather than reusing stale pixels',
    () async {
      final target = entry(paths.join(root.path, '2.png'));
      final opening = viewer.openFolder(
        root.path,
        preferredFilePath: target.id,
        initialEntry: target,
      );
      await scanStarted(index, 1);
      final changed = entry(target.id, bytes: 20);
      index.calls.single.complete(result([changed]));
      await opening;
      expect(viewer.currentEntry, same(changed));
    },
  );

  test('old scan cannot replace a newer target', () async {
    final old = entry(paths.join(root.path, '1.png'));
    final next = entry(paths.join(root.path, '2.png'));
    final first = viewer.openFolder(
      root.path,
      preferredFilePath: old.id,
      initialEntry: old,
    );
    await scanStarted(index, 1);
    final second = viewer.openFolder(
      root.path,
      preferredFilePath: next.id,
      initialEntry: next,
    );
    await scanStarted(index, 2);
    index.calls[1].complete(result([next]));
    await second;
    index.calls[0].complete(result([old]));
    await first;
    expect(viewer.currentEntry, same(next));
  });

  test(
    'scan failure leaves the opened target usable with navigation unavailable',
    () async {
      final target = entry(paths.join(root.path, '1.png'));
      final opening = viewer.openFolder(
        root.path,
        preferredFilePath: target.id,
        initialEntry: target,
      );
      await scanStarted(index, 1);
      index.calls.single.completeError(const FileSystemException('denied'));
      await opening;
      expect(viewer.currentEntry, same(target));
      expect(viewer.isIndexing, isFalse);
      expect(viewer.navigationPending, isTrue);
      expect(viewer.errorMessage, contains('denied'));
    },
  );

  test('deleted target reconciles to the remaining collection', () async {
    final target = entry(paths.join(root.path, '1.png'));
    final remaining = entry(paths.join(root.path, '2.png'));
    final opening = viewer.openFolder(
      root.path,
      preferredFilePath: target.id,
      initialEntry: target,
    );
    await scanStarted(index, 1);
    index.calls.single.complete(result([remaining]));
    await opening;
    expect(viewer.currentEntry, same(remaining));
    expect(viewer.navigationPending, isFalse);
  });

  test(
    'unknown extensions keep the scan policy before publishing a target',
    () async {
      final target = entry(paths.join(root.path, 'image.unknown'));
      final opening = viewer.openFolder(
        root.path,
        preferredFilePath: target.id,
        initialEntry: target,
      );
      expect(viewer.currentEntry, isNull);
      expect(viewer.navigationPending, isFalse);
      await scanStarted(index, 1);
      index.calls.single.complete(result([]));
      await opening;
      expect(viewer.entries, isEmpty);
    },
  );
}
