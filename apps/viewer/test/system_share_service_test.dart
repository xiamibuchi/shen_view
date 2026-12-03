import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/application/image_source.dart';
import 'package:shen_view/src/application/system_share_service.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemShareService.channel, null),
  );
  for (final outcome in ['complete', 'cancel', 'fail']) {
    test('archive share holds its file until system $outcome', () async {
      final source = _Source();
      final entry = ImageEntry.fromSource(
        source: source,
        format: ImageFormat.png,
        byteLength: 4,
        modifiedAt: DateTime(2026),
      );
      final pending = Completer<bool>();
      final invoked = Completer<void>();
      messenger.setMockMethodCallHandler(SystemShareService.channel, (
        call,
      ) async {
        expect(call.method, 'share');
        expect((call.arguments as Map)['path'], source.file.absolute.path);
        invoked.complete();
        return pending.future;
      });
      final operation = const SystemShareService().share(entry);
      await invoked.future;
      expect(source.released, isFalse);
      if (outcome == 'fail') {
        final expectation = expectLater(
          operation,
          throwsA(isA<PlatformException>()),
        );
        pending.completeError(PlatformException(code: 'share_failed'));
        await expectation;
      } else {
        pending.complete(outcome == 'complete');
        expect(await operation, outcome == 'complete');
      }
      expect(source.released, isTrue);
    });
  }
}

class _Source implements ImageSource {
  final file = File('archive cache/图片 "原图".png');
  bool released = false;
  @override
  String get id => 'book.zip::图片.png';
  @override
  String get name => '图片.png';
  @override
  String get relativePath => name;
  @override
  bool get sensitive => false;
  @override
  Future<SourceFileLease> acquireFile({DecodeRequest? request}) async =>
      SourceFileLease(
        file,
        onRelease: () async {
          released = true;
        },
      );
}
