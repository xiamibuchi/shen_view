@Tags(['platform'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:shen_view/src/application/archive_service.dart';
import 'package:shen_view/src/presentation/viewer_bottom_bar.dart';
import 'package:shen_view/l10n/app_localizations.dart';
import 'package:shen_view/src/domain/folder_index_result.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';
import 'package:shen_view/src/presentation/viewer_page.dart';
import 'package:shen_view/src/presentation/zoomable_viewport.dart';
import 'package:shen_view/src/presentation/resource_image.dart';

import 'support/delayed_folder_index.dart';
import 'support/viewer_test_workspace.dart';

void main() {
  testWidgets(
    'shows the window before decoding and keeps zoom when the strip requests the scan',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('target-widget-');
      final config = SettledConfigStore(
        filePath: paths.join(root.path, 'settings.json'),
      );
      addTearDown(() => disposeViewerWorkspace(tester, root, config));
      final file = File('testdata/formats/format_static.png')
          .copySync(paths.join(root.path, '2.png'));
      final stat = file.statSync();
      final target = ImageEntry(
        file: file,
        format: ImageFormat.png,
        width: null,
        height: null,
        byteLength: stat.size,
        modifiedAt: DateTime.fromMillisecondsSinceEpoch(
          stat.modified.millisecondsSinceEpoch,
        ),
      );
      final index = DelayedIndex();
      final pixels = find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      );
      var revealed = 0;
      var revealedWithPixels = false;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('window_manager');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'isFullScreen' || 'isMaximized' || 'isAlwaysOnTop' => false,
          _ => null,
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ViewerPage(
            initialPath: paths.join(root.path, '.', '2.png'),
            onStartupReady: () {
              revealed++;
              revealedWithPixels = pixels.evaluate().isNotEmpty;
            },
            archiveService: ArchiveService(
              cachePolicy: ArchiveCachePolicy(
                directory: Directory(paths.join(root.path, 'cache')),
              ),
            ),
            indexService: index,
            configStore: config,
            initialSettings: const ViewerSettings(
              openRecentOnNewWindow: false,
              showThumbnails: false,
              showDirectoryPanel: false,
              watchFolderChanges: false,
              recentOpenEnabled: false,
            ),
          ),
        ),
      );
      await _until(
        tester,
        () =>
            revealed == 1 &&
            pixels.evaluate().isNotEmpty &&
            find.byType(ZoomableViewport).evaluate().isNotEmpty,
      );
      expect(revealedWithPixels, isFalse);
      expect(index.calls, isEmpty);
      expect(find.byType(ViewerBottomBar, skipOffstage: false), findsNothing);
      await tester.tap(find.byKey(const ValueKey('navigation.thumbnails')));
      await _until(tester, () => index.calls.length == 1);
      final controller = tester
          .widget<ViewerBottomBar>(find.byType(ViewerBottomBar))
          .controller;
      expect(controller.navigationPending, isTrue);
      final viewport = tester.widget<ZoomableViewport>(
        find.byType(ZoomableViewport),
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        ),
        findsWidgets,
      );
      viewport.controller.value = Matrix4.identity()
        ..scaleByDouble(2, 2, 1, 1)
        ..translateByDouble(-12, -8, 0, 1);
      await tester.pump();
      final before = viewport.controller.value.clone();
      final beforeImage = tester
          .widgetList<ResourceImage>(find.byType(ResourceImage))
          .firstWhere((image) => paths.equals(image.entry.id, file.path));
      final beforeVersion = beforeImage.resources.version(beforeImage.entry);
      index.calls.single.complete(
        FolderIndexResult(
          images: [target],
          containers: const [],
          childFolders: const [],
          truncated: false,
          scannedDirectoryCount: 1,
        ),
      );
      await _until(tester, () => !controller.navigationPending);
      expect(viewport.controller.value, before);
      final afterImage = tester
          .widgetList<ResourceImage>(find.byType(ResourceImage))
          .firstWhere((image) => paths.equals(image.entry.id, file.path));
      expect(afterImage.resources.version(afterImage.entry), beforeVersion);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _until(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}
