import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/file_association_service.dart';
import 'package:shen_view/src/domain/viewer_shortcuts.dart';
import 'package:shen_view/src/presentation/file_associations_dialog.dart';
import 'package:shen_view/src/presentation/macos_viewer_menu.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';
import 'package:shen_view/l10n/app_localizations.dart';

import '../tool/macos_document_types.dart';
import 'support/style_review_fonts.dart';

void main() {
  StyleReviewBinding();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(FileAssociationService.macChannel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'associations') {
        return {
          'mode': 'macos',
          'extensions': {
            for (final ext in FileAssociationFormats.all)
              ext: {'registered': true, 'isDefault': ext == 'png'},
          },
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter/menu'),
      (_) async => null,
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(FileAssociationService.macChannel, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter/menu'),
      null,
    );
  });

  test(
    'macOS document declarations cover supported image and comic suffixes',
    () {
      final source = File('macos/Runner/Info.plist')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(source, contains(macosDocumentTypesXml()));
      expect(
        macosDocumentTypes.values
            .expand((group) => group.$1.split(' '))
            .toSet(),
        FileAssociationFormats.all,
      );
    },
  );

  test(
    'macOS reads candidates separately and writes only explicit defaults',
    () async {
      const service = FileAssociationService(platform: TargetPlatform.macOS);
      expect(service.isSupported, isTrue);
      final state = await service.read();
      expect(state.isMacOS, isTrue);
      expect(state.registered, FileAssociationFormats.all);
      expect(state.defaults, {'png'});
      expect(calls.map((call) => call.method), ['associations']);
      await service.update({'png', 'jpg'});
      expect(calls.last.method, 'setDefaults');
      expect(calls.last.arguments, ['jpg', 'png']);
      await expectLater(service.update({'exe'}), throwsArgumentError);
    },
  );

  testWidgets('macOS defaults require selecting types and an explicit apply', (
    tester,
  ) async {
    const service = FileAssociationService(platform: TargetPlatform.macOS);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const Scaffold(body: FileAssociationsDialog(service: service)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('在 Windows 中选择默认应用'), findsNothing);
    expect(calls.where((call) => call.method == 'setDefaults'), isEmpty);
    final toggle = find.byKey(const ValueKey('association.jpg'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: toggle, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('associations.apply')));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'setDefaults').single.arguments,
      ['jpg'],
    );
    expect(find.text('已更新所选格式的默认应用。同类扩展名共享系统默认应用。'), findsOneWidget);
  });

  for (final size in [const Size(600, 460), const Size(1000, 800)]) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('macOS associations layout $size dark=$dark scale=$scale', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final capture = Platform.environment['MACOS_UI_CAPTURE_DIR'];
          final fontPath = Platform.environment['MACOS_UI_FONT'];
          if (capture != null && fontPath != null) {
            await tester.runAsync(() async {
              for (final family in ['.AppleSystemUIFont', 'PingFang SC']) {
                await (FontLoader(family)..addFont(
                      File(fontPath).readAsBytes().then(ByteData.sublistView),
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
            MaterialApp(
              theme: dark
                  ? AppTheme.dark(platform: TargetPlatform.macOS)
                  : AppTheme.light(platform: TargetPlatform.macOS),
              locale: const Locale('zh'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const Scaffold(
                body: RepaintBoundary(
                  key: ValueKey('associations.capture'),
                  child: FileAssociationsDialog(
                    service: FileAssociationService(
                      platform: TargetPlatform.macOS,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final apply = find.byKey(const ValueKey('associations.apply'));
          await tester.ensureVisible(apply);
          await tester.pumpAndSettle();
          final rect = tester.getRect(apply);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(size.height));
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(calls.where((call) => call.method == 'setDefaults'), isEmpty);
          if (capture != null) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('associations.capture')),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              try {
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(
                  '$capture/associations-${size.width.toInt()}-$dark-$scale.png',
                );
                await file.parent.create(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
              } finally {
                image.dispose();
              }
            });
          }
        });
      }
    }
  }

  Future<void> pumpMenu(
    WidgetTester tester, {
    bool hasImage = true,
    bool settingsOpen = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MacViewerMenu(
          execute: (command) => calls.add(MethodCall(command.name)),
          binding: (command) => ViewerShortcutBindings.defaults.binding(
            command,
            platform: TargetPlatform.macOS,
          ),
          hasImage: hasImage,
          hasNavigation: hasImage,
          readOnly: false,
          settingsOpen: settingsOpen,
          share: () => calls.add(const MethodCall('share')),
          child: const Scaffold(body: TextField()),
        ),
      ),
    );
    await tester.pump();
  }

  PlatformMenuItem menuItem(WidgetTester tester, String label) => tester
      .widget<PlatformMenuBar>(find.byType(PlatformMenuBar))
      .menus
      .expand(
        (menu) => [
          menu,
          ...menu.descendants.expand((item) => [item, ...item.members]),
        ],
      )
      .firstWhere((item) => item.label == label);

  testWidgets('system menus dispatch settings, navigation, zoom and share', (
    tester,
  ) async {
    await pumpMenu(tester);
    for (final label in [
      'Settings…',
      'Previous Image',
      'Next Image',
      'Zoom In',
      'Rotate Clockwise',
      'Share…',
    ]) {
      menuItem(tester, label).onSelected!();
    }
    expect(calls.map((call) => call.method), [
      'settings',
      'previousImage',
      'nextImage',
      'zoomIn',
      'rotate',
      'share',
    ]);
    final settings = menuItem(tester, 'Settings…').shortcut! as SingleActivator;
    expect(settings.meta, isTrue);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('empty viewer and text focus disable image shortcuts', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') calls.add(call);
      return null;
    });
    await pumpMenu(tester, hasImage: false);
    expect(menuItem(tester, 'Rotate Clockwise').onSelected, isNull);
    expect(menuItem(tester, 'Open Image…').onSelected, isNotNull);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'menu text');
    await tester.pump();
    expect(menuItem(tester, 'Paste').onSelected, isNotNull);
    expect(menuItem(tester, 'Previous Image').onSelected, isNull);
    menuItem(tester, 'Select All').onSelected!();
    await tester.pump();
    menuItem(tester, 'Copy').onSelected!();
    await tester.pump();
    expect(calls.last.method, 'Clipboard.setData');
    expect((calls.last.arguments as Map)['text'], 'menu text');
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('close and quit use the persistence-aware window close path', (
    tester,
  ) async {
    await pumpMenu(tester);
    menuItem(tester, 'Close Window').onSelected!();
    menuItem(tester, 'Quit ShenView').onSelected!();
    await tester.pump();
    expect(calls.map((call) => call.method), ['close', 'close']);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
