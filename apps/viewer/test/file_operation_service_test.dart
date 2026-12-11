import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/file_operation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('shenview/file_operations');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final file = File('图片 空格 "引号".heif').absolute;

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('macOS reveals, copies and trashes paths through native APIs', () async {
    final service = FileOperationService(platform: TargetPlatform.macOS);
    await service.reveal(file);
    await service.copyFile(file);
    await service.moveToTrash(file);
    expect(calls.map((call) => call.method), ['reveal', 'copyFile', 'trash']);
    for (final call in calls) {
      expect(call.arguments, {'path': file.path});
    }
  });

  test(
    'native failures reach the caller instead of reporting success',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(
          code: 'file_missing',
          message: 'File no longer exists',
        );
      });
      final service = FileOperationService(platform: TargetPlatform.macOS);
      await expectLater(
        service.reveal(file),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        service.copyFile(file),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        service.moveToTrash(file),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test('Windows reveal continues using its existing native channel', () async {
    const windows = MethodChannel('shenview/explorer_reveal');
    messenger.setMockMethodCallHandler(windows, (call) async {
      expect(call.method, 'reveal');
      expect(call.arguments, {'path': file.path});
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(windows, null));
    await FileOperationService(platform: TargetPlatform.windows).reveal(file);
    expect(calls, isEmpty);
  });
}
