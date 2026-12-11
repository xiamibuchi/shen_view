import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shen_view/src/application/file_association_service.dart';
import 'package:shen_view/src/domain/viewer_shortcuts.dart';
import 'package:shen_view/src/presentation/macos_viewer_menu.dart';
import 'package:shen_view/src/presentation/components/app_input.dart';
import 'package:shen_view/src/presentation/theme/app_theme.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'macOS type registration, app text context menu and share providers',
    (tester) async {
      await windowManager.ensureInitialized();
      await windowManager.setSize(const Size(1264, 800));
      // Live integration tests only pump frames after the desktop window is visible.
      await windowManager.show();
      await windowManager.focus();
      const service = FileAssociationService();
      final before = await service.read();
      expect(before.mode, 'macos');
      expect(before.registered, containsAll(FileAssociationFormats.all));
      const fixtures = String.fromEnvironment('NATIVE_DECODER_FIXTURES');
      final sample = '$fixtures/format_static.png';
      final providers = await MacViewerMenu.channel.invokeListMethod<String>(
        'shareServices',
        sample,
      );
      expect(providers, isNotEmpty);
      await expectLater(
        MacViewerMenu.channel.invokeMethod('share', {
          'path': '$fixtures/missing-file.png',
        }),
        throwsA(isA<PlatformException>()),
      );
      final fallback = await MacViewerMenu.channel.invokeListMethod<String>(
        'finderOrder',
        '$fixtures/missing-folder',
      );
      expect(fallback, isNull);

      final controller = TextEditingController(text: 'Context menu 图片');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(platform: TargetPlatform.macOS),
          home: MacViewerMenu(
            execute: (_) {},
            binding: (command) => ViewerShortcutBindings.defaults.binding(
              command,
              platform: TargetPlatform.macOS,
            ),
            hasImage: true,
            hasNavigation: true,
            settingsOpen: false,
            allowNewWindow: false,
            share: () {},
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  child: AppInput(controller: controller, focusNode: focus),
                ),
              ),
            ),
          ),
        ),
      );
      final menu = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
      expect(menu.menus.map((item) => item.label), isNot(contains('Edit')));
      final previous = await Clipboard.getData(Clipboard.kTextPlain);
      const text = 'Context menu 图片';
      Future<void> openTextMenu() async {
        focus.requestFocus();
        await tester.pump();
        await tester.tapAt(
          tester.getTopLeft(find.byType(EditableText)) + const Offset(20, 12),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
      }

      Future<void> selectAction(String label) async {
        final action = find.text(label);
        expect(
          action,
          findsOneWidget,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .join(', '),
        );
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      try {
        focus.requestFocus();
        await tester.pump();
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(controller.selection.textInside(controller.text), text);
        await openTextMenu();
        await selectAction('Copy');
        expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, text);
        await openTextMenu();
        await selectAction('Cut');
        expect(controller.text, isEmpty);
        expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, text);
        await openTextMenu();
        await selectAction('Paste');
        expect(controller.text, text);
      } finally {
        await Clipboard.setData(ClipboardData(text: previous?.text ?? ''));
      }
      await tester.pumpWidget(const SizedBox());
      final after = await service.read();
      expect(
        after.defaults,
        before.defaults,
        reason: 'Reading support must never change defaults',
      );
      final report = <String, Object>{
        'registeredExtensions': before.registered.toList()..sort(),
        'nativeEditMenuAbsent': true,
        'appTextContextMenu': ['copy', 'cut', 'paste'],
        'textSelectAllShortcut': true,
        'sharingServices': providers!,
        'missingFinderWindowFallsBack': true,
        'defaultsUnchanged': true,
        'airDropTransferTested': false,
        'liveFinderSortTested': false,
      };
      binding.reportData = report;
      const output = String.fromEnvironment('MACOS_INTEGRATION_REPORT');
      if (output.isNotEmpty) {
        await File(output)
            .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      }
    },
    // LaunchServices registration and share providers need a logged-in desktop session.
    skip: !Platform.isMacOS || Platform.environment['CI'] == 'true',
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
