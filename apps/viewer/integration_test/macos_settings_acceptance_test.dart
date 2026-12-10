import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shen_view/main.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/locale_controller.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/settings_page.dart';
import 'package:shen_view/src/presentation/recent_open_page.dart';
import 'package:shen_view/src/presentation/viewer_bottom_bar.dart';
import 'package:shen_view/src/presentation/zoomable_viewport.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'macOS startup and reset use recent items and hidden panels by default',
    (tester) async {
      await windowManager.ensureInitialized();
      final workspace = await Directory.systemTemp.createTemp(
        'settings-defaults-',
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await workspace.delete(recursive: true);
      });
      final image = await File('testdata/formats/format_static.png')
          .copy('${workspace.path}/sample.png');
      final store = AppConfigStore(filePath: '${workspace.path}/settings.json');
      await store.write({
        'session': {'recentFolder': workspace.path},
      });
      final capture = GlobalKey();
      Future<void> open(String key, {String? path}) => tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: ShenViewApp(
            key: ValueKey(key),
            initialPath: path,
            initialSettings: const ViewerSettings(
              localeCode: 'zh',
              watchFolderChanges: false,
            ),
            localeController: AppLocaleController()..setPreference('zh'),
            configStore: store,
          ),
        ),
      );
      await windowManager.setSize(const Size(1264, 800));
      // Live integration tests only pump frames after the desktop window is visible.
      await windowManager.show();
      await open('recent');
      await until(
        tester,
        () => find.byType(RecentOpenPage).evaluate().isNotEmpty,
      );
      expect(find.byType(ZoomableViewport), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open('explicit', path: image.path);
      await until(
        tester,
        () => find.byType(ZoomableViewport).evaluate().isNotEmpty,
      );
      expect(find.byType(RecentOpenPage), findsNothing);
      expect(find.byType(ViewerBottomBar), findsNothing);
      expect(find.byKey(const ValueKey('directory.panel')), findsNothing);
      await tester.pumpAndSettle();
      await snapshot(tester, capture, 'default-panels-hidden');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await until(
        tester,
        () => find.byType(ViewerBottomBar).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('navigation.directory')));
      await until(
        tester,
        () =>
            find.byKey(const ValueKey('directory.panel')).evaluate().isNotEmpty,
      );
      await settings(tester);
      await tester.tap(find.byKey(const ValueKey('settings.resetAll')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复所有设置').last);
      await tester.pumpAndSettle();
      final back = find.byTooltip('返回').evaluate().isNotEmpty
          ? find.byTooltip('返回')
          : find.byTooltip('Back');
      await tester.tap(back);
      await until(tester, () => find.byType(SettingsPage).evaluate().isEmpty);
      await until(
        tester,
        () => find.byType(ViewerBottomBar).evaluate().isEmpty,
      );
      expect(find.byKey(const ValueKey('directory.panel')), findsNothing);
      ViewerSettings? saved;
      for (var i = 0; i < 100; i++) {
        saved = await ViewerSettings.load(store: store);
        if (saved == const ViewerSettings()) break;
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(saved, const ViewerSettings());
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'macOS settings change native and viewer behavior and survive reopening',
    (tester) async {
      await windowManager.ensureInitialized();
      final originalOnTop = await windowManager.isAlwaysOnTop();
      final workspace = await Directory.systemTemp.createTemp(
        'settings-acceptance-',
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await windowManager.setAlwaysOnTop(originalOnTop);
        await workspace.delete(recursive: true);
      });
      final images = await Directory('${workspace.path}/images').create();
      final bytes = await File('testdata/formats/format_static.png')
          .readAsBytes();
      for (var i = 1; i <= 3; i++) {
        await File('${images.path}/0$i.png').writeAsBytes(bytes);
      }
      final store = AppConfigStore(filePath: '${workspace.path}/settings.json');
      final capture = GlobalKey();
      Future<void> open(ViewerSettings settings, String key) async {
        await settings.save(store: store);
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: ShenViewApp(
              key: ValueKey(key),
              initialPath: '${images.path}/01.png',
              initialSettings: settings,
              initialThemeMode: settings.themeMode,
              localeController: AppLocaleController()
                ..setPreference(settings.localeCode),
              configStore: store,
            ),
          ),
        );
        await until(
          tester,
          () => find.byType(ViewerBottomBar).evaluate().isNotEmpty,
        );
        await until(tester, () => bar(tester).controller.entries.length == 3);
      }

      await windowManager.setSize(const Size(1264, 800));
      await windowManager.show();
      await open(
        const ViewerSettings(
          openRecentOnNewWindow: false,
          showThumbnails: true,
          localeCode: 'zh',
          showDirectoryPanel: false,
          watchFolderChanges: false,
          recentOpenEnabled: false,
        ),
        'first',
      );
      await settings(tester);
      await tester.tap(find.text('窗口保持置顶'));
      for (var i = 0; i < 100 && !await windowManager.isAlwaysOnTop(); i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(await windowManager.isAlwaysOnTop(), isTrue);
      await select(tester, 'settings.language', 'English');
      await until(
        tester,
        () => find.text('Language & windows').evaluate().isNotEmpty,
      );
      await select(tester, 'settings.language', '简体中文');
      await until(tester, () => find.text('语言与窗口').evaluate().isNotEmpty);
      await section(tester, 'appearance');
      await select(tester, 'settings.theme', '浅色');
      await until(
        tester,
        () =>
            Theme.of(tester.element(find.byType(SettingsPage))).brightness ==
            Brightness.light,
      );
      await snapshot(tester, capture, 'light');
      await select(tester, 'settings.theme', '深色');
      await until(
        tester,
        () =>
            Theme.of(tester.element(find.byType(SettingsPage))).brightness ==
            Brightness.dark,
      );
      await snapshot(tester, capture, 'dark');
      await section(tester, 'browsing');
      await select(tester, 'settings.sortOrder', '文件名降序');
      await tester.tap(find.byTooltip('返回'));
      await until(tester, () => find.byType(SettingsPage).evaluate().isEmpty);
      await until(
        tester,
        () => bar(tester).controller.entries.first.name == '03.png',
      );
      expect(bar(tester).controller.entries.map((e) => e.name), [
        '03.png',
        '02.png',
        '01.png',
      ]);
      await settings(tester);
      await section(tester, 'browsing');
      await tester.ensureVisible(find.text('自动刷新文件夹'));
      await tester.tap(find.text('自动刷新文件夹'));
      await tester.tap(find.byTooltip('返回'));
      await until(tester, () => find.byType(SettingsPage).evaluate().isEmpty);
      await until(tester, () => bar(tester).controller.watchFolderChanges);
      await File('${images.path}/04.png').writeAsBytes(bytes);
      await until(tester, () => bar(tester).controller.entries.length == 4);
      await File('${images.path}/04.png').delete();
      await until(tester, () => bar(tester).controller.entries.length == 3);
      final saved = await ViewerSettings.load(store: store);
      expect(saved.alwaysOnTop, isTrue);
      expect(saved.sortOrder, SortOrder.nameDescending);
      expect(saved.watchFolderChanges, isTrue);
      expect(saved.themeMode, ViewerThemeMode.dark);
      expect(saved.localeCode, 'zh');
      expect(saved.showThumbnails, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await open(saved, 'reopened');
      expect(await windowManager.isAlwaysOnTop(), isTrue);
      expect(bar(tester).controller.entries.first.name, '03.png');
      expect(bar(tester).controller.watchFolderChanges, isTrue);
      expect(
        Theme.of(tester.element(find.byType(ZoomableViewport))).brightness,
        Brightness.dark,
      );
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

ViewerBottomBar bar(WidgetTester tester) =>
    tester.widget(find.byType(ViewerBottomBar));

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

Future<void> settings(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.comma);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await until(tester, () => find.byType(SettingsPage).evaluate().isNotEmpty);
  await tester.pumpAndSettle();
}

Future<void> section(WidgetTester tester, String name) async {
  final nav = find.byKey(ValueKey('settings.nav.$name'));
  await tester.ensureVisible(nav);
  await tester.tap(nav);
  await tester.pumpAndSettle();
}

Future<void> select(WidgetTester tester, String key, String label) async {
  final control = find.byKey(ValueKey(key));
  await tester.ensureVisible(control);
  await tester.tap(control);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> snapshot(WidgetTester tester, GlobalKey key, String name) async {
  const output = String.fromEnvironment('SETTINGS_ACCEPTANCE_CAPTURE');
  if (output.isEmpty) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$output/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}
