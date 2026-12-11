import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/application/image_source.dart';
import 'package:shen_view/src/application/system_share_service.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory workspace;
  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('share-test-');
  });
  tearDown(() => workspace.delete(recursive: true));
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemShareService.channel, null),
  );
  for (final outcome in ['complete', 'cancel', 'fail']) {
    test('archive share holds its file until system $outcome', () async {
      final source = _Source(
        await File(paths.join(workspace.path, 'entry-cache.png'))
            .writeAsBytes([1, 2, 3, 4]),
      );
      final entry = _entry(source);
      final pending = Completer<bool>();
      final invoked = Completer<void>();
      late File shared;
      messenger.setMockMethodCallHandler(SystemShareService.channel, (
        call,
      ) async {
        expect(call.method, 'share');
        shared = File((call.arguments as Map)['path'] as String);
        expect(paths.basename(shared.path), source.name);
        expect(shared.path, isNot(source.file.absolute.path));
        expect(await shared.readAsBytes(), [1, 2, 3, 4]);
        invoked.complete();
        return pending.future;
      });
      final operation = const SystemShareService().share(entry);
      await invoked.future;
      expect(source.released, isFalse);
      expect(await shared.exists(), isTrue);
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
      expect(await shared.parent.exists(), isFalse);
      expect(await source.file.readAsBytes(), [1, 2, 3, 4]);
    });
  }

  test(
    'concurrent shares of the same name keep separate files and lifetimes',
    () async {
      final sources = [
        _Source(
          await File(paths.join(workspace.path, 'first.png')).writeAsBytes([1]),
        ),
        _Source(
          await File(paths.join(workspace.path, 'second.png'))
              .writeAsBytes([2]),
        ),
      ];
      final files = <File>[];
      final pending = [Completer<bool>(), Completer<bool>()];
      final firstInvoked = Completer<void>();
      final bothInvoked = Completer<void>();
      messenger.setMockMethodCallHandler(SystemShareService.channel, (
        call,
      ) async {
        final index = files.length;
        files.add(File((call.arguments as Map)['path'] as String));
        if (files.length == 1) firstInvoked.complete();
        if (files.length == 2) bothInvoked.complete();
        return pending[index].future;
      });
      final first = const SystemShareService().share(_entry(sources[0]));
      await firstInvoked.future;
      final second = const SystemShareService().share(_entry(sources[1]));
      await bothInvoked.future;
      expect(files[0].parent.path, isNot(files[1].parent.path));
      expect(paths.basename(files[0].path), sources[0].name);
      expect(paths.basename(files[1].path), sources[1].name);
      expect(await files[0].readAsBytes(), [1]);
      expect(await files[1].readAsBytes(), [2]);
      pending[0].complete(false);
      expect(await first, isFalse);
      expect(await files[0].parent.exists(), isFalse);
      expect(await files[1].exists(), isTrue);
      expect(sources[1].released, isFalse);
      pending[1].complete(true);
      expect(await second, isTrue);
      expect(await files[1].parent.exists(), isFalse);
      expect(sources.every((source) => source.released), isTrue);
    },
  );

  test(
    'copy failure releases the source without invoking native sharing',
    () async {
      final source = _Source(File(paths.join(workspace.path, 'missing.png')));
      var calls = 0;
      messenger.setMockMethodCallHandler(SystemShareService.channel, (_) async {
        calls++;
        return true;
      });
      await expectLater(
        const SystemShareService().share(_entry(source)),
        throwsA(isA<FileSystemException>()),
      );
      expect(source.released, isTrue);
      expect(calls, 0);
    },
  );

  test('a source name cannot escape the share directory', () async {
    final source = _Source(
      await File(paths.join(workspace.path, 'cache.png')).writeAsBytes([1]),
      name: '../outside.png',
    );
    await expectLater(
      const SystemShareService().share(_entry(source)),
      throwsStateError,
    );
    expect(source.released, isTrue);
  });

  test('local images share the original path and keep the file', () async {
    final file = await File(paths.join(workspace.path, '原图.png'))
        .writeAsBytes([1, 2]);
    messenger.setMockMethodCallHandler(SystemShareService.channel, (
      call,
    ) async {
      expect((call.arguments as Map)['path'], file.absolute.path);
      return false;
    });
    final entry = ImageEntry(
      file: file,
      format: ImageFormat.png,
      width: 1,
      height: 1,
      byteLength: 2,
      modifiedAt: DateTime(2026),
    );
    expect(await const SystemShareService().share(entry), isFalse);
    expect(await file.readAsBytes(), [1, 2]);
  });
}

ImageEntry _entry(_Source source) => ImageEntry.fromSource(
  source: source,
  format: ImageFormat.png,
  byteLength: 4,
  modifiedAt: DateTime(2026),
);

class _Source implements ImageSource {
  _Source(this.file, {this.name = '图片 "原图".png'});
  final File file;
  bool released = false;
  @override
  String get id => 'book.zip::图片.png';
  @override
  final String name;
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
