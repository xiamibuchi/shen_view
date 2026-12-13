import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shen_view/main.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/locale_controller.dart';
import 'package:shen_view/src/domain/viewer_mode.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/auto_play_status.dart';
import 'package:shen_view/src/presentation/color_picker_overlay.dart';
import 'package:shen_view/src/presentation/comic_strip_viewport.dart';
import 'package:shen_view/src/presentation/grid_overview.dart';
import 'package:shen_view/src/presentation/print_preview_dialog.dart';
import 'package:shen_view/src/presentation/settings_page.dart';
import 'package:shen_view/src/presentation/viewer_bottom_bar.dart';
import 'package:shen_view/src/presentation/zoomable_viewport.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final report = <String, Object>{};
  tearDownAll(() async {
    binding.reportData = report;
    const output = String.fromEnvironment('MENU_ACCEPTANCE_REPORT');
    if (output.isNotEmpty) {
      final file = File(output);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
    }
  });

  for (final archive in [false, true]) {
    testWidgets(
      'macOS menu commands affect the actual ${archive ? "archive" : "folder"} viewer',
      (tester) async {
        final host = await openViewer(tester, archive: archive);
        final controller = bar(tester).controller;
        expect(controller.currentIndex, 0);
        expect(() => item(tester, '新建窗口'), throwsStateError);
        await invoke(tester, '下一张');
        await until(tester, () => controller.currentIndex == 1);
        await invoke(tester, '上一张');
        await until(tester, () => controller.currentIndex == 0);
        await invoke(tester, '上一张');
        expect(controller.currentIndex, 0);
        final scale = viewport(tester).controller.value.getMaxScaleOnAxis();
        await invoke(tester, '放大');
        expect(
          viewport(tester).controller.value.getMaxScaleOnAxis(),
          greaterThan(scale),
        );
        final enlarged = viewport(tester).controller.value.getMaxScaleOnAxis();
        await invoke(tester, '缩小');
        expect(
          viewport(tester).controller.value.getMaxScaleOnAxis(),
          lessThan(enlarged),
        );
        await invoke(tester, '实际大小');
        expect(viewport(tester).contentSize, const Size(4096, 2160));
        expect(
          viewport(tester).controller.value.getMaxScaleOnAxis(),
          closeTo(1, 0.001),
        );
        await invoke(tester, '适应窗口');
        int rotation() => tester
            .widget<RotatedBox>(
              find
                  .descendant(
                    of: find.byType(ZoomableViewport),
                    matching: find.byType(RotatedBox),
                  )
                  .first,
            )
            .quarterTurns;
        expect(rotation(), 0);
        await invoke(tester, '顺时针旋转');
        expect(rotation(), 1);
        await invoke(tester, '水平翻转');
        final transforms = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(ZoomableViewport),
            matching: find.byType(Transform),
          ),
        );
        expect(transforms.any((w) => w.transform.entry(0, 0) < 0), isTrue);
        await invoke(tester, '目录');
        expect(find.byKey(const ValueKey('directory.panel')), findsOneWidget);
        await invoke(tester, '目录');
        expect(find.byKey(const ValueKey('directory.panel')), findsNothing);
        await invoke(tester, '信息');
        expect(find.byTooltip(RegExp('^隐藏信息')), findsOneWidget);
        await invoke(tester, '信息');
        await invoke(tester, '缩略图');
        expect(find.byType(ViewerBottomBar), findsNothing);
        await invoke(tester, '缩略图');
        expect(find.byType(ViewerBottomBar), findsOneWidget);
        await invoke(tester, '打印…');
        await until(
          tester,
          () => find.byType(PrintPreviewDialog).evaluate().isNotEmpty,
        );
        expect(
          tester
              .widget<PrintPreviewDialog>(find.byType(PrintPreviewDialog))
              .imageBytes,
          isNotEmpty,
        );
        await tester.tap(find.byKey(const ValueKey('print.cancel')));
        await tester.pumpAndSettle();
        await invoke(tester, '无边框');
        expect(find.byType(ViewerBottomBar), findsNothing);
        expect(
          find.byKey(const ValueKey('viewer.statusSurface')),
          findsNothing,
        );
        await invoke(tester, '无边框');
        expect(find.byType(ViewerBottomBar), findsOneWidget);
        await fullscreen(tester, true);
        await fullscreen(tester, false);
        await invoke(tester, '设置…');
        await until(
          tester,
          () => find.byType(SettingsPage).evaluate().isNotEmpty,
        );
        for (final label in [
          '设置…',
          '打开图片…',
          '打开文件夹…',
          '下一张',
          '打印…',
          '目录',
          '无边框',
        ]) {
          expect(item(tester, label).onSelected, isNull, reason: label);
        }
        expect(item(tester, '全屏').onSelected, isNotNull);
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(item(tester, '下一张').onSelected, isNotNull);
        await capture(
          tester,
          host.capture,
          archive ? 'archive-menu-result' : 'folder-menu-result',
        );
        report[archive ? 'archiveMenuCommands' : 'folderMenuCommands'] =
            'passed';
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      // Native menus, fullscreen and printing need a logged-in desktop session.
      skip: !Platform.isMacOS || Platform.environment['CI'] == 'true',
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  testWidgets(
    'macOS toolbar actions and narrow overflow retain their effects',
    (tester) async {
      final host = await openViewer(tester);
      await toolbar(tester, '顺时针旋转');
      await toolbar(tester, '水平翻转');
      await toolbar(tester, '打印');
      await until(
        tester,
        () => find.byType(PrintPreviewDialog).evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('print.cancel')));
      await tester.pumpAndSettle();
      await toolbar(tester, '开始自动播放');
      await until(
        tester,
        () => find.byType(AutoPlayStatusIndicator).evaluate().isNotEmpty,
      );
      final playback = tester
          .widget<AutoPlayStatusIndicator>(find.byType(AutoPlayStatusIndicator))
          .controller;
      expect(playback.playing, isTrue);
      await toolbar(tester, '暂停自动播放');
      expect(playback.playing, isFalse);
      await toolbar(tester, '停止自动播放');
      expect(playback.active, isFalse);
      await toolbar(tester, '颜色拾取');
      expect(find.byType(ColorPickerOverlay), findsOneWidget);
      await toolbar(tester, '颜色拾取');
      expect(find.byType(ColorPickerOverlay), findsNothing);
      for (final (label, mode) in [
        ('双页', ViewerMode.doublePage),
        ('长图', ViewerMode.longImage),
        ('连续阅读', ViewerMode.comic),
        ('单页', ViewerMode.single),
      ]) {
        await toolbar(tester, '查看方式');
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        expect(bar(tester).mode, mode);
        if (mode == ViewerMode.comic) {
          expect(find.byType(ComicStripViewport), findsOneWidget);
        }
      }
      await toolbar(tester, '查看方式');
      await tester.tap(find.text('网格总览').last);
      await tester.pumpAndSettle();
      expect(find.byType(GridOverview), findsOneWidget);
      await toolbar(tester, '查看方式');
      await tester.tap(find.text('单页').last);
      await tester.pumpAndSettle();
      expect(find.byType(GridOverview), findsNothing);
      await toolbar(tester, '查看顺序');
      expect(find.text('文件夹顺序'), findsNothing);
      await tester.tap(find.text('文件名降序').last);
      await until(
        tester,
        () => bar(tester).controller.entries.first.name == '03.png',
      );
      await toolbar(tester, '窗口置顶');
      await nativeState(tester, windowManager.isAlwaysOnTop, true);
      await toolbar(tester, '取消置顶');
      await nativeState(tester, windowManager.isAlwaysOnTop, false);
      await windowManager.setSize(const Size(600, 460));
      await tester.pumpAndSettle();
      await toolbar(tester, '颜色拾取');
      expect(find.byType(ColorPickerOverlay), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('colorPicker.close')));
      await tester.pumpAndSettle();
      await capture(tester, host.capture, 'narrow-toolbar-result');
      expect(tester.takeException(), isNull);
      report['toolbarAndOverflow'] = 'passed';
    },
    // Native menus, fullscreen and printing need a logged-in desktop session.
    skip: !Platform.isMacOS || Platform.environment['CI'] == 'true',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

PlatformMenuItem item(WidgetTester tester, String label) => tester
    .widget<PlatformMenuBar>(find.byType(PlatformMenuBar))
    .menus
    .expand(
      (m) => [
        m,
        ...m.descendants.expand((i) => [i, ...i.members]),
      ],
    )
    .firstWhere((i) => i.label == label);
ViewerBottomBar bar(WidgetTester tester) =>
    tester.widget(find.byType(ViewerBottomBar));
ZoomableViewport viewport(WidgetTester tester) =>
    tester.widget(find.byType(ZoomableViewport));

Future<void> invoke(WidgetTester tester, String label) async {
  debugPrint('Menu action: $label');
  final command = item(tester, label);
  expect(command.onSelected, isNotNull, reason: label);
  command.onSelected!();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> toolbar(WidgetTester tester, String label) async {
  debugPrint('Toolbar action: $label');
  final button = find.byTooltip(
    RegExp(
      '^${RegExp.escape(label)}'
      r'(?: ·|$)',
    ),
  );
  if (button.hitTestable().evaluate().isEmpty) {
    final text = find.text(label).hitTestable();
    if (text.evaluate().isNotEmpty) {
      await tester.tap(text.first);
    } else {
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
    }
  } else {
    await tester.tap(button.hitTestable().first);
  }
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

Future<void> nativeState(
  WidgetTester tester,
  Future<bool> Function() read,
  bool expected,
) async {
  for (var i = 0; i < 150; i++) {
    if (await read() == expected) return;
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(await read(), expected);
}

class _FullscreenObserver with WindowListener {
  bool? completed;

  @override
  void onWindowEnterFullScreen() => completed = true;

  @override
  void onWindowLeaveFullScreen() => completed = false;
}

Future<void> fullscreen(WidgetTester tester, bool expected) async {
  final observer = _FullscreenObserver();
  windowManager.addListener(observer);
  try {
    await invoke(tester, '全屏');
    // AppKit changes the style mask before the fullscreen animation finishes.
    await until(tester, () => observer.completed == expected);
    expect(await windowManager.isFullScreen(), expected);
  } finally {
    windowManager.removeListener(observer);
  }
}

Future<({GlobalKey capture})> openViewer(
  WidgetTester tester, {
  bool archive = false,
}) async {
  await windowManager.ensureInitialized();
  await windowManager.show();
  await windowManager.focus();
  await windowManager.setFullScreen(false);
  await windowManager.setAlwaysOnTop(false);
  await windowManager.setSize(const Size(1264, 800));
  final root = await Directory.systemTemp.createTemp('menu-acceptance-');
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await windowManager.setFullScreen(false);
    await windowManager.setAlwaysOnTop(false);
    await root.delete(recursive: true);
  });
  final images = await Directory('${root.path}/images').create();
  final zip = Archive();
  for (var i = 1; i <= 3; i++) {
    final bytes = await File('testdata/formats/format_static.png')
        .readAsBytes();
    await File('${images.path}/0$i.png').writeAsBytes(bytes);
    zip.addFile(ArchiveFile.bytes('0$i.png', bytes));
  }
  final comic = File('${root.path}/sample.cbz');
  await comic.writeAsBytes(ZipEncoder().encodeBytes(zip));
  const settings = ViewerSettings(
    localeCode: 'zh',
    showThumbnails: true,
    watchFolderChanges: false,
    recentOpenEnabled: false,
    animationAutoPlay: false,
    interaction: ViewerInteractionSettings(transition: ImageTransition.none),
  );
  final store = AppConfigStore(filePath: '${root.path}/config.json');
  await settings.save(store: store);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: ShenViewApp(
        key: ValueKey(root.path),
        initialPath: archive ? comic.path : '${images.path}/01.png',
        initialSettings: settings,
        localeController: AppLocaleController()..setPreference('zh'),
        configStore: store,
      ),
    ),
  );
  await until(tester, () => find.byType(ViewerBottomBar).evaluate().isNotEmpty);
  await until(
    tester,
    () =>
        bar(tester).controller.entries.length == 3 &&
        !bar(tester).controller.navigationPending,
  );
  await until(
    tester,
    () => find
        .descendant(
          of: find.byType(ZoomableViewport),
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image != null,
          ),
        )
        .evaluate()
        .isNotEmpty,
  );
  await tester.pumpAndSettle();
  return (capture: key);
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  const output = String.fromEnvironment('MENU_ACCEPTANCE_CAPTURE');
  if (output.isEmpty) return;
  await tester.pump();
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
