import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shen_view/src/application/decode_scheduler.dart';
import 'package:shen_view/src/application/image_resource_service.dart';
import 'package:shen_view/src/application/metadata_service.dart';
import 'package:shen_view/src/domain/image_entry.dart';
import 'package:shen_view/src/domain/image_format.dart';

void main() {
  testWidgets('thumbnail metadata waits for the target frame, then resumes', (
    tester,
  ) async {
    final resources = ImageResourceService();
    addTearDown(resources.dispose);
    final file = File('testdata/formats/format_static.png');
    final entry = ImageEntry(
      file: file,
      format: ImageFormat.png,
      width: null,
      height: null,
      byteLength: file.lengthSync(),
      modifiedAt: DateTime(2026),
    );
    await tester.runAsync(() async {
      resources.setForegroundPending(true);
      var ready = false;
      final background = resources
          .metadata(entry, priority: DecodePriority.visibleThumbnail)
          .then((value) {
            ready = true;
            return value;
          });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ready, isFalse);
      final foreground = resources.metadata(
        entry,
        priority: DecodePriority.foreground,
      );
      expect(
        await foreground.timeout(const Duration(seconds: 5)),
        isA<ImageMetadata>(),
      );
      await background;
      expect(ready, isTrue);
      final second = ImageEntry(
        file: file.absolute,
        format: ImageFormat.png,
        width: null,
        height: null,
        byteLength: file.lengthSync(),
        modifiedAt: DateTime(2026),
      );
      var resumed = false;
      final waiting = resources
          .metadata(second, priority: DecodePriority.visibleThumbnail)
          .then((_) => resumed = true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(resumed, isFalse);
      resources.setForegroundPending(false);
      await waiting.timeout(const Duration(seconds: 5));
      expect(resumed, isTrue);
    });
  });
}
