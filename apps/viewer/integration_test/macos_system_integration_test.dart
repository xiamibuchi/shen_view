import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shen_view/src/application/file_association_service.dart';
import 'package:shen_view/src/domain/viewer_shortcuts.dart';
import 'package:shen_view/src/presentation/macos_viewer_menu.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'macOS type registration, native edit menu and share providers',
    (tester) async {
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

      final controller = TextEditingController(text: 'Native menu copy 图片');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: MacViewerMenu(
            execute: (_) {},
            binding: (command) => ViewerShortcutBindings.defaults.binding(
              command,
              platform: TargetPlatform.macOS,
            ),
            hasImage: true,
            hasNavigation: true,
            readOnly: false,
            settingsOpen: false,
            share: () {},
            child: Scaffold(
              body: TextField(controller: controller, focusNode: focus),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      await tester.pump();
      final previous = await Clipboard.getData(Clipboard.kTextPlain);
      try {
        final menu = tester.widget<PlatformMenuBar>(
          find.byType(PlatformMenuBar),
        );
        final copy = menu.menus
            .expand(
              (item) =>
                  item.descendants.expand((child) => [child, ...child.members]),
            )
            .firstWhere((item) => item.label == 'Copy');
        copy.onSelected!();
        await tester.pump();
        final copied = await Clipboard.getData(Clipboard.kTextPlain);
        expect(
          copied?.text == controller.text,
          isTrue,
          reason: 'The edit menu must copy the focused Flutter selection',
        );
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
        'nativeTextCopy': true,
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
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
