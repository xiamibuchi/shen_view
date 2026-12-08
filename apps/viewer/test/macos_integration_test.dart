import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/file_association_service.dart';
import 'package:shen_view/src/domain/viewer_shortcuts.dart';
import 'package:shen_view/src/presentation/file_associations_dialog.dart';
import 'package:shen_view/src/presentation/components/app_button.dart';
import 'package:shen_view/src/presentation/components/app_switch.dart';
import 'package:shen_view/src/presentation/macos_viewer_menu.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';
import 'package:shen_view/l10n/app_localizations.dart';

import '../tool/macos_document_types.dart';
import 'support/style_review_fonts.dart';

Future<void> pumpAssociations(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(platform: TargetPlatform.macOS),
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const Scaffold(
        body: FileAssociationsDialog(
          service: FileAssociationService(platform: TargetPlatform.macOS),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> selectType(WidgetTester tester, String extension) async {
  final row = find.byKey(ValueKey('association.$extension'));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
  await tester.pumpAndSettle();
}

void main() {
  StyleReviewBinding();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var defaults = <String>{'png'};
  var confirmUpdates = true;
  var failAfterPartialUpdate = false;
  setUp(() {
    calls.clear();
    defaults = {'png'};
    confirmUpdates = true;
    failAfterPartialUpdate = false;
    messenger.setMockMethodCallHandler(FileAssociationService.macChannel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'associations') {
        return {
          'mode': 'macos',
          'extensions': {
            for (final ext in FileAssociationFormats.all)
              ext: {'registered': true, 'isDefault': defaults.contains(ext)},
          },
        };
      }
      if (call.method == 'setDefaults' && confirmUpdates) {
        final selected = Set<String>.from(call.arguments as List);
        defaults.addAll(selected);
        if (selected.contains('jpg')) defaults.addAll({'jpeg', 'jpe'});
        if (failAfterPartialUpdate) {
          defaults.remove('jpg');
          throw PlatformException(code: 'association_failed');
        }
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
    for (final ext in ['png', 'jpg', 'jpeg', 'jpe']) {
      final toggle = tester.widget<AppSwitch>(
        find.byKey(ValueKey('association.$ext')),
      );
      expect(toggle.value, isTrue);
      expect(toggle.enabled, isFalse);
    }
    expect(
      tester
          .widget<AppButton>(find.byKey(const ValueKey('associations.apply')))
          .onPressed,
      isNull,
    );

    await tester.pumpWidget(const SizedBox());
    await pumpAssociations(tester);
    expect(
      tester
          .widget<AppSwitch>(find.byKey(const ValueKey('association.jpg')))
          .value,
      isTrue,
    );
  });

  testWidgets(
    'macOS verifies defaults instead of reporting unconfirmed success',
    (tester) async {
      confirmUpdates = false;
      await pumpAssociations(tester);
      await selectType(tester, 'jpg');
      await tester.tap(find.byKey(const ValueKey('associations.apply')));
      await tester.pumpAndSettle();
      expect(find.textContaining('以下格式尚未确认为默认应用：.jpg'), findsOneWidget);
      expect(find.text('已更新所选格式的默认应用。同类扩展名共享系统默认应用。'), findsNothing);
      expect(
        tester
            .widget<AppSwitch>(find.byKey(const ValueKey('association.jpg')))
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<AppSwitch>(find.byKey(const ValueKey('association.png')))
            .value,
        isTrue,
      );
    },
  );

  testWidgets('macOS rereads defaults after a partially failed update', (
    tester,
  ) async {
    failAfterPartialUpdate = true;
    await pumpAssociations(tester);
    await selectType(tester, 'bmp');
    await selectType(tester, 'jpg');
    await tester.tap(find.byKey(const ValueKey('associations.apply')));
    await tester.pumpAndSettle();
    expect(find.textContaining('未能完成所有更改'), findsOneWidget);
    expect(
      tester
          .widget<AppSwitch>(find.byKey(const ValueKey('association.bmp')))
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<AppSwitch>(find.byKey(const ValueKey('association.jpg')))
          .value,
      isFalse,
    );
    expect(calls.where((call) => call.method == 'associations'), hasLength(2));
  });

  testWidgets(
    'macOS current defaults stay selected while pending choices can be cleared',
    (tester) async {
      await pumpAssociations(tester);
      final png = find.byKey(const ValueKey('association.png'));
      expect(tester.widget<AppSwitch>(png).value, isTrue);
      expect(tester.widget<AppSwitch>(png).enabled, isFalse);
      expect(
        tester
            .widget<AppButton>(find.byKey(const ValueKey('associations.apply')))
            .onPressed,
        isNull,
      );
      final all = find.text('全选').first;
      await tester.ensureVisible(all);
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppSwitch>(find.byKey(const ValueKey('association.jpg')))
            .value,
        isTrue,
      );
      await tester.tap(find.text('取消选择'));
      await tester.pumpAndSettle();
      expect(tester.widget<AppSwitch>(png).value, isTrue);
      expect(
        tester
            .widget<AppSwitch>(find.byKey(const ValueKey('association.jpg')))
            .value,
        isFalse,
      );
      expect(calls.where((call) => call.method == 'setDefaults'), isEmpty);
    },
  );

  for (final size in [const Size(600, 460), const Size(1000, 800)]) {
    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('macOS associations layout $size dark=$dark scale=$scale', (
          tester,
        ) async {
          defaults = {'apng', 'arw', 'png'};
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
          final scroll = find.byKey(const ValueKey('associations.scroll'));
          final surface = find
              .descendant(
                of: find.byType(Dialog),
                matching: find.byType(Material),
              )
              .first;
          expect(tester.getRect(scroll).right, tester.getRect(surface).right);
          expect(find.byType(Scrollable), findsOneWidget);
          await tester.drag(scroll, const Offset(0, -200));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.getRect(apply), rect);
          if (capture != null) {
            final mouse = await tester.createGesture(
              kind: ui.PointerDeviceKind.mouse,
            );
            await mouse.addPointer(
              location: tester.getRect(scroll).centerRight - const Offset(2, 0),
            );
            addTearDown(mouse.removePointer);
            await tester.pump(const Duration(milliseconds: 200));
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
    bool allowNewWindow = false,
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
          settingsOpen: settingsOpen,
          allowNewWindow: allowNewWindow,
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

  testWidgets('new-window menu follows the current instance mode', (
    tester,
  ) async {
    await pumpMenu(tester);
    expect(() => menuItem(tester, 'New Window'), throwsStateError);
    await pumpMenu(tester, allowNewWindow: true);
    expect(menuItem(tester, 'New Window').shortcut, isNotNull);
    menuItem(tester, 'New Window').onSelected!();
    expect(calls.map((call) => call.method), ['newWindow']);
    await pumpMenu(tester, allowNewWindow: true, settingsOpen: true);
    expect(menuItem(tester, 'New Window').onSelected, isNull);
    await pumpMenu(tester);
    expect(() => menuItem(tester, 'New Window'), throwsStateError);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('system menus dispatch settings, navigation, zoom and share', (
    tester,
  ) async {
    await pumpMenu(tester);
    expect(() => menuItem(tester, 'Edit'), throwsStateError);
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
    await pumpMenu(tester, hasImage: false);
    expect(menuItem(tester, 'Rotate Clockwise').onSelected, isNull);
    expect(menuItem(tester, 'Open Image…').onSelected, isNotNull);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'menu text');
    await tester.pump();
    expect(menuItem(tester, 'Previous Image').onSelected, isNull);
    expect(menuItem(tester, 'Share…').onSelected, isNull);
    for (final label in [
      'Edit',
      'Undo',
      'Redo',
      'Cut',
      'Copy',
      'Paste',
      'Select All',
    ]) {
      expect(() => menuItem(tester, label), throwsStateError);
    }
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
