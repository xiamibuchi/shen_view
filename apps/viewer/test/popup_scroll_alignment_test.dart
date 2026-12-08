import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/l10n/app_localizations.dart';
import 'package:shen_view/src/application/color_picker_controller.dart';
import 'package:shen_view/src/application/color_picker_service.dart';
import 'package:shen_view/src/presentation/archive_password_dialog.dart';
import 'package:shen_view/src/presentation/color_picker_overlay.dart';
import 'package:shen_view/src/presentation/components/app_dialog.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    for (final dark in [false, true]) {
      for (final size in [const Size(600, 460), const Size(1000, 800)]) {
        for (final scale in [1.0, 1.5]) {
          final name = '${platform.name}-$dark-${size.width.toInt()}-$scale';
          Widget host(Widget child) => RepaintBoundary(
            key: const ValueKey('popup.capture'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark
                  ? AppTheme.dark(platform: platform)
                  : AppTheme.light(platform: platform),
              locale: const Locale('zh'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(body: child),
            ),
          );

          void configure(WidgetTester tester) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
          }

          testWidgets('color picker scroll reaches panel edge $name', (
            tester,
          ) async {
            configure(tester);
            final controller = ColorPickerController()..setActive(true);
            addTearDown(controller.dispose);
            controller.chooseRecent(
              const PickedColor(red: 37, green: 99, blue: 235, alpha: 255),
            );
            final font = Platform.environment['POPUP_SCROLL_FONT'];
            if (font != null) {
              await tester.runAsync(() async {
                for (final family in [
                  '.AppleSystemUIFont',
                  'Segoe UI Variable',
                ]) {
                  await (FontLoader(family)..addFont(
                        File(font).readAsBytes().then(ByteData.sublistView),
                      ))
                      .load();
                }
                for (final weight in ['Regular', 'Filled']) {
                  await (FontLoader(
                        'packages/fluentui_system_icons/FluentSystemIcons-$weight',
                      )..addFont(
                        rootBundle.load(
                          'packages/fluentui_system_icons/fonts/FluentSystemIcons-$weight.ttf',
                        ),
                      ))
                      .load();
                }
              });
            }
            await tester.pumpWidget(
              host(
                ColorPickerOverlay(
                  controller: controller,
                  bottomInset: 60,
                  onClose: () {},
                  onFormatChanged: (_) {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            final scroll = find.byKey(const ValueKey('colorPicker.scroll'));
            final panel = find.byKey(const ValueKey('colorPicker.panel'));
            expect(tester.getRect(scroll).right, tester.getRect(panel).right);
            final viewport = find
                .descendant(of: scroll, matching: find.byType(Scrollable))
                .first;
            expect(tester.getRect(viewport).right, tester.getRect(panel).right);
            final close = find.byKey(const ValueKey('colorPicker.close'));
            final closeBefore = tester.getRect(close);
            await tester.drag(scroll, const Offset(0, -240));
            await tester.pumpAndSettle();
            expect(tester.getRect(close), closeBefore);
            expect(tester.takeException(), isNull);
            final capture = Platform.environment['POPUP_SCROLL_CAPTURE_DIR'];
            if (capture != null) {
              final mouse = await tester.createGesture(
                kind: ui.PointerDeviceKind.mouse,
              );
              await mouse.addPointer(
                location:
                    tester.getRect(scroll).centerRight - const Offset(2, 0),
              );
              await tester.pump(const Duration(milliseconds: 200));
              final boundary = tester.renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('popup.capture')),
              );
              await tester.runAsync(() async {
                final image = await boundary.toImage();
                try {
                  final bytes = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  final file = File('$capture/picker-$name.png');
                  await file.parent.create(recursive: true);
                  await file.writeAsBytes(bytes!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
              await mouse.removePointer();
            }
            await tester.pumpWidget(const SizedBox());
          });

          testWidgets(
            'common and password dialogs scroll at surface edge $name',
            (tester) async {
              configure(tester);
              for (final dialog in [
                const AppConfirmDialog(
                  title: '确认删除',
                  content: Text('较长的确认说明，检查受限窗口中的滚动区域。'),
                  cancelLabel: '取消',
                  confirmLabel: '删除',
                ),
                const ArchivePasswordDialog(
                  archiveName: '漫画合集.cbz',
                  error: ArchivePasswordError.wrongPassword,
                ),
              ]) {
                await tester.pumpWidget(host(dialog));
                await tester.pumpAndSettle();
                final surface = find
                    .descendant(
                      of: find.byType(Dialog),
                      matching: find.byType(Material),
                    )
                    .first;
                final scroll = find
                    .descendant(
                      of: find.byType(Dialog),
                      matching: find.byType(Scrollable),
                    )
                    .first;
                expect(scroll, findsOneWidget);
                expect(
                  tester.getRect(scroll).right,
                  tester.getRect(surface).right,
                );
                expect(tester.takeException(), isNull);
                await tester.pumpWidget(const SizedBox());
              }
            },
          );
        }
      }
    }
  }
}
