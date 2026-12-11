import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:printing/printing.dart';
import 'package:shen_view/src/application/file_operation_service.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'macOS Finder, clipboard and Trash APIs handle Unicode paths',
    (tester) async {
      await tester.pumpWidget(const SizedBox());
      final directory = await Directory.systemTemp.createTemp(
        'shenview-file-actions-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/图片 空格 "引号".png');
      await file.writeAsBytes([1, 2, 3, 4]);
      final previous = await Clipboard.getData(Clipboard.kTextPlain);
      final service = FileOperationService();
      await service.reveal(file);
      await service.copyFile(file);
      await Clipboard.setData(ClipboardData(text: file.path));
      expect((await Clipboard.getData(Clipboard.kTextPlain))?.text, file.path);
      final copy = await file.copy('${directory.path}/另存副本.png');
      expect(await copy.readAsBytes(), await file.readAsBytes());
      await service.moveToTrash(file);
      expect(await file.exists(), isFalse);
      expect(await copy.exists(), isTrue);
      await expectLater(
        service.reveal(file),
        throwsA(isA<PlatformException>()),
      );
      await Clipboard.setData(ClipboardData(text: previous?.text ?? ''));
      final printers = await Printing.listPrinters();
      final report = {
        'finderRequestAccepted': true,
        'fileClipboardWriteAccepted': true,
        'copyPathRoundtrip': true,
        'fileCopyBytesMatch': true,
        'trashRemovedDisposableFile': true,
        'printerEnumerationSucceeded': true,
        'printerCount': printers.length,
        'physicalPrintTested': false,
        'nativeOpenSavePanelsTested': false,
      };
      binding.reportData = report;
      final output = const String.fromEnvironment('MACOS_OPERATIONS_REPORT');
      if (output.isNotEmpty) {
        await File(output)
            .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
    // Finder, clipboard and printer enumeration need a logged-in desktop session;
    // GitHub's macOS runner can wait indefinitely for Finder and time out here.
    skip: !Platform.isMacOS || Platform.environment['CI'] == 'true',
  );
}
