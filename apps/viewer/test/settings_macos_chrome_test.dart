import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/l10n/app_localizations.dart';
import 'package:shen_view/src/application/decoder_registry.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';
import 'package:shen_view/src/presentation/settings_page.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    for (final width in [600.0, 1280.0]) {
      for (final dark in [false, true]) {
        testWidgets(
          'settings header clears native controls $platform $width dark=$dark',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, 800);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);
            var theme = (dark ? AppTheme.dark() : AppTheme.light()).copyWith(
              platform: platform,
            );
            final fontPath = Platform.environment['MACOS_UI_FONT'];
            if (fontPath != null) {
              await tester.runAsync(() async {
                await (FontLoader('MacReview')..addFont(
                      File(fontPath).readAsBytes().then(ByteData.sublistView),
                    ))
                    .load();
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
              theme = theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'MacReview'),
              );
            }
            final key = GlobalKey<NavigatorState>();
            await tester.pumpWidget(
              MaterialApp(
                navigatorKey: key,
                theme: theme,
                locale: const Locale('zh'),
                supportedLocales: AppLocalizations.supportedLocales,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                home: const SizedBox(),
              ),
            );
            key.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => RepaintBoundary(
                  key: const ValueKey('settings.capture'),
                  child: SettingsPage(
                    settings: const ViewerSettings(),
                    onChanged: (_) {},
                    decoderRegistry: DecoderRegistry(),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final back = tester.getRect(find.byTooltip('返回'));
            expect(
              back.top,
              greaterThanOrEqualTo(platform == TargetPlatform.macOS ? 44 : 14),
            );
            if (platform == TargetPlatform.windows) {
              expect(back.top, lessThan(44));
            }
            expect(tester.takeException(), isNull);
            final capture = Platform.environment['MACOS_UI_CAPTURE_DIR'];
            if (capture != null && platform == TargetPlatform.macOS) {
              final boundary = tester.renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('settings.capture')),
              );
              await tester.runAsync(() async {
                final image = await boundary.toImage();
                try {
                  final bytes = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  final directory = Directory(capture)
                    ..createSync(recursive: true);
                  File(
                    '${directory.path}/settings-${width.toInt()}-${dark ? 'dark' : 'light'}.png',
                  ).writeAsBytesSync(bytes!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
            }
            await tester.tap(find.byTooltip('返回'));
            await tester.pumpAndSettle();
            expect(find.byType(SettingsPage), findsNothing);
          },
        );
      }
    }
  }
}
