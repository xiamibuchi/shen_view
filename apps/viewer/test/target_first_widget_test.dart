import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/l10n/app_localizations.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/domain/folder_index_result.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';
import 'package:shen_view/src/presentation/viewer_page.dart';
import 'package:shen_view/src/presentation/zoomable_viewport.dart';
import 'package:shen_view/src/presentation/resource_image.dart';

import 'support/delayed_folder_index.dart';

void main() {
  testWidgets(
    'the target renders and keeps user zoom when directory navigation arrives',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('target-widget-');
      addTearDown(() => root.deleteSync(recursive: true));
      final file = File('testdata/formats/format_static.png')
          .copySync('${root.path}/2.png');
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
            initialPath: file.path,
            indexService: index,
            configStore: AppConfigStore(filePath: '${root.path}/settings.json'),
            initialSettings: const ViewerSettings(
              showDirectoryPanel: false,
              watchFolderChanges: false,
              recentOpenEnabled: false,
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 100 && find.byType(ZoomableViewport).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(index.calls, hasLength(1));
      expect(find.byType(ZoomableViewport), findsOneWidget);
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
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
          .firstWhere((image) => image.entry.id == file.path);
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
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(viewport.controller.value, before);
      final afterImage = tester
          .widgetList<ResourceImage>(find.byType(ResourceImage))
          .firstWhere((image) => image.entry.id == file.path);
      expect(afterImage.resources.version(afterImage.entry), beforeVersion);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
