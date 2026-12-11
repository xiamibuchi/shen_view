import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shen_view/main.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/locale_controller.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/viewer_bottom_bar.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'macOS offers six local sorts and migrates legacy folder order',
    (tester) async {
      await windowManager.ensureInitialized();
      await windowManager.setSize(const Size(1264, 800));
      // Live integration tests only pump frames after the desktop window is visible.
      await windowManager.show();
      final root = await Directory.systemTemp.createTemp(
        'shenview-local-sorts-',
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await root.delete(recursive: true);
      });
      final folder = await Directory('${root.path}/images').create();
      final bytes = await File('testdata/formats/format_static.png')
          .readAsBytes();
      for (final (name, padding, day) in [
        ('01 amber.png', 0, 2),
        ('02 blue.png', 200, 4),
        ('03 cyan.png', 100, 1),
        ('04 jade.png', 300, 3),
      ]) {
        final file = File('${folder.path}/$name');
        await file.writeAsBytes([...bytes, ...List.filled(padding, 0)]);
        await file.setLastModified(DateTime.utc(2026, 11, day));
      }
      final capture = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: ShenViewApp(
            initialPath: '${folder.path}/01 amber.png',
            initialSettings: const ViewerSettings(
              openRecentOnNewWindow: false,
              showThumbnails: true,
              localeCode: 'zh',
              sortOrder: SortOrder.fileSystem,
              showDirectoryPanel: false,
              watchFolderChanges: false,
              recentOpenEnabled: false,
            ),
            configStore: AppConfigStore(filePath: '${root.path}/settings.json'),
            localeController: AppLocaleController()..setPreference('zh'),
          ),
        ),
      );
      for (
        var i = 0;
        i < 200 && find.byType(ViewerBottomBar).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final controller = tester
          .widget<ViewerBottomBar>(find.byType(ViewerBottomBar))
          .controller;
      for (var i = 0; i < 200 && controller.entries.length != 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(controller.sortOrder, SortOrder.nameAscending);
      expect(controller.entries, hasLength(4));
      const cases = [
        ('文件名升序', SortOrder.nameAscending, [1, 2, 3, 4]),
        ('文件名降序', SortOrder.nameDescending, [4, 3, 2, 1]),
        ('文件大小升序', SortOrder.sizeAscending, [1, 3, 2, 4]),
        ('文件大小降序', SortOrder.sizeDescending, [4, 2, 3, 1]),
        ('修改时间最新', SortOrder.modifiedNewest, [2, 4, 1, 3]),
        ('修改时间最早', SortOrder.modifiedOldest, [3, 1, 4, 2]),
      ];
      for (final (label, order, expected) in cases) {
        await tester.tap(find.text('查看顺序').first);
        await tester.pumpAndSettle();
        expect(find.text('文件夹顺序'), findsNothing);
        for (final (label, _, _) in cases) {
          expect(find.text(label), findsOneWidget);
        }
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(controller.sortOrder, order);
        List<int> actual() => controller.entries
            .map((entry) => int.parse(entry.name.substring(0, 2)))
            .toList();
        for (
          var i = 0;
          i < 100 && actual().join(',') != expected.join(',');
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(actual(), expected);
      }
      await tester.tapAt(
        const Offset(350, 300),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看顺序').last);
      await tester.pumpAndSettle();
      expect(find.text('文件夹顺序'), findsNothing);
      for (final (label, _, _) in cases) {
        expect(find.text(label), findsOneWidget);
      }
      const output = String.fromEnvironment('LOCAL_SORT_CAPTURE');
      if (output.isNotEmpty) {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(output).writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
