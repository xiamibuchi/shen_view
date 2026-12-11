import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:image/image.dart' as imaging;
import 'package:shen_view/main.dart';
import 'package:shen_view/src/application/app_config_store.dart';
import 'package:shen_view/src/application/locale_controller.dart';
import 'package:shen_view/src/application/svg_resources.dart';
import 'package:shen_view/src/application/svg_webview_session.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/viewer_bottom_bar.dart';
import 'package:shen_view/src/presentation/svg_image.dart';
import 'package:shen_view/src/presentation/zoomable_viewport.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'macOS folder and comic navigation render in both themes and window sizes',
    (tester) async {
      await windowManager.ensureInitialized();
      final workspace = await Directory.systemTemp.createTemp(
        'shenview-macos-acceptance-',
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await workspace.delete(recursive: true);
      });
      final images = await Directory('${workspace.path}/图片 空格').create();
      final archive = Archive();
      for (final (name, fixture) in [
        ('001.png', 'format_static.png'),
        ('002.jpg', 'format_static.jpg'),
      ]) {
        final bytes = await File('testdata/formats/$fixture').readAsBytes();
        await File('${images.path}/$name').writeAsBytes(bytes);
        archive.addFile(ArchiveFile.bytes(name, bytes));
      }
      final comic = File('${workspace.path}/漫画 空格.cbz');
      await comic.writeAsBytes(ZipEncoder().encodeBytes(archive));

      for (final mode in [ViewerThemeMode.light, ViewerThemeMode.dark]) {
        for (final size in [const Size(1264, 800), const Size(600, 460)]) {
          await windowManager.setSize(size);
          await windowManager.show();
          await tester.pump(const Duration(milliseconds: 200));
          for (final isArchive in [false, true]) {
            final name =
                '${mode.name}-${size.width.toInt()}-${isArchive ? 'comic' : 'folder'}';
            final capture = GlobalKey();
            await tester.pumpWidget(
              RepaintBoundary(
                key: capture,
                child: ShenViewApp(
                  key: ValueKey(name),
                  initialPath: isArchive
                      ? comic.path
                      : '${images.path}/001.png',
                  initialThemeMode: mode,
                  initialSettings: ViewerSettings(
                    openRecentOnNewWindow: false,
                    showThumbnails: true,
                    localeCode: 'zh',
                    themeMode: mode,
                    showDirectoryPanel: false,
                    watchFolderChanges: false,
                    recentOpenEnabled: false,
                  ),
                  configStore: AppConfigStore(
                    filePath: '${workspace.path}/$name.json',
                  ),
                  localeController: AppLocaleController()..setPreference('zh'),
                ),
              ),
            );
            ViewerBottomBar bar() =>
                tester.widget(find.byType(ViewerBottomBar));
            bool pixelsReady() => find
                .descendant(
                  of: find.byType(ZoomableViewport),
                  matching: find.byWidgetPredicate(
                    (widget) => widget is RawImage && widget.image != null,
                  ),
                )
                .evaluate()
                .isNotEmpty;
            await _until(
              tester,
              () =>
                  find.byType(ViewerBottomBar).evaluate().isNotEmpty &&
                  !bar().controller.navigationPending &&
                  bar().controller.entries.length == 2 &&
                  pixelsReady(),
            );
            expect(bar().controller.isArchiveView, isArchive);
            expect(bar().controller.currentIndex, 0);
            expect(
              Theme.of(tester.element(find.byType(ZoomableViewport)))
                  .brightness,
              mode == ViewerThemeMode.dark ? Brightness.dark : Brightness.light,
            );
            final viewport = tester.widget<ZoomableViewport>(
              find.byType(ZoomableViewport),
            );
            final before = viewport.controller.value.getMaxScaleOnAxis();
            await tester.sendKeyEvent(LogicalKeyboardKey.equal);
            await _until(
              tester,
              () => viewport.controller.value.getMaxScaleOnAxis() > before,
            );
            final firstImage = _mainImage(tester);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await _until(
              tester,
              () =>
                  bar().controller.currentIndex == 1 &&
                  pixelsReady() &&
                  !identical(_mainImage(tester), firstImage),
            );
            final secondImage = _mainImage(tester);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
            await _until(
              tester,
              () =>
                  bar().controller.currentIndex == 0 &&
                  pixelsReady() &&
                  !identical(_mainImage(tester), secondImage),
            );
            await tester.pump(const Duration(milliseconds: 250));
            expect(tester.takeException(), isNull, reason: name);
            const output = String.fromEnvironment('MACOS_ACCEPTANCE_CAPTURES');
            if (output.isNotEmpty) {
              await Directory(output).create(recursive: true);
              final boundary =
                  capture.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage();
              try {
                final png = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                await File('$output/$name.png')
                    .writeAsBytes(png!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            }
            await tester.pumpWidget(const SizedBox());
            await tester.pumpAndSettle();
          }
        }
      }
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'macOS WKWebView renders complex SVG pixels and reuses its session',
    (tester) async {
      await windowManager.setSize(const Size(1264, 800));
      final resources = SvgResources();
      final session = SvgWebViewSession();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 250));
        session.dispose();
        resources.dispose();
      });
      Object? failure;
      Object? keepAlive;
      for (final name in [
        'css_variables.svg',
        'embedded_font.svg',
        'foreign_object.svg',
        'smil.svg',
        'css_animation.svg',
      ]) {
        final file = File('testdata/svg/$name').absolute;
        final resource = await resources.read(file);
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 400,
                height: 200,
                child: SvgImage(
                  file: file,
                  resources: resources,
                  session: session,
                  allowWebView: true,
                  onFallback: () =>
                      failure = StateError('Unexpected SVG fallback'),
                  errorBuilder: (_, error, _) {
                    failure = error;
                    return Text('$error');
                  },
                ),
              ),
            ),
          ),
        );
        await _until(tester, () {
          expect(failure, isNull, reason: name);
          return resources.snapshot(resource.version) != null;
        });
        keepAlive ??= session.keepAlive;
        expect(identical(keepAlive, session.keepAlive), isTrue);
        final bytes = resources.snapshot(resource.version)!;
        final pixels = imaging.decodePng(bytes)!;
        expect(pixels.data!.any((pixel) => pixel.a > 0), isTrue);
        if (name == 'css_variables.svg') {
          expect(
            pixels.getPixel(pixels.width ~/ 4, pixels.height ~/ 2).r,
            closeTo(192, 3),
          );
          expect(
            pixels.getPixel(pixels.width * 3 ~/ 4, pixels.height ~/ 2).b,
            greaterThan(245),
          );
        }
        const output = String.fromEnvironment('MACOS_ACCEPTANCE_CAPTURES');
        if (output.isNotEmpty) {
          await Directory(output).create(recursive: true);
          await File('$output/$name.png').writeAsBytes(bytes);
        }
        expect(tester.takeException(), isNull, reason: name);
      }
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'macOS viewer presents developed camera RAW pixels',
    (tester) async {
      await windowManager.ensureInitialized();
      await windowManager.setSize(const Size(1264, 800));
      final workspace = await Directory.systemTemp.createTemp('macos-raw-');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await workspace.delete(recursive: true);
      });
      for (final name in ['raw_nikon_d2h.nef', 'raw_canon_white_paper.cr2']) {
        await tester.pumpWidget(
          ShenViewApp(
            key: ValueKey(name),
            initialPath: File('testdata/formats/$name').absolute.path,
            initialSettings: const ViewerSettings(
              openRecentOnNewWindow: false,
              showThumbnails: true,
              localeCode: 'zh',
              watchFolderChanges: false,
              recentOpenEnabled: false,
              autoHdr: false,
            ),
            configStore: AppConfigStore(
              filePath: '${workspace.path}/$name.json',
            ),
            localeController: AppLocaleController()..setPreference('zh'),
          ),
        );
        await _until(tester, () => _mainImage(tester) != null);
        final image = _mainImage(tester)!;
        expect(image.width, greaterThan(100));
        expect(image.height, greaterThan(100));
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var hasColor = false;
        for (var offset = 0; offset < bytes.lengthInBytes; offset += 4) {
          if (bytes.getUint8(offset) > 20 && bytes.getUint8(offset + 3) > 0) {
            hasColor = true;
            break;
          }
        }
        expect(hasColor, isTrue, reason: name);
        const output = String.fromEnvironment('MACOS_ACCEPTANCE_CAPTURES');
        if (output.isNotEmpty) {
          await Directory(output).create(recursive: true);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$output/$name.png')
              .writeAsBytes(png!.buffer.asUint8List());
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

ui.Image? _mainImage(WidgetTester tester) {
  final images = find.descendant(
    of: find.byType(ZoomableViewport),
    matching: find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image != null,
    ),
  );
  return images.evaluate().isEmpty
      ? null
      : tester.widget<RawImage>(images.first).image;
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
    if (ready()) return;
  }
  fail('macOS viewer did not reach the expected navigation or pixel state');
}
