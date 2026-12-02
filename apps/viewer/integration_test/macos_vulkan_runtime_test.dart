import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as paths;
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/application/hdr_decoder.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'macOS app initializes its bundled Vulkan driver before Dart',
    (tester) async {
      final manifestPath = Platform.environment['VK_DRIVER_FILES'];
      expect(manifestPath, isNotNull);
      final contents = paths.normalize(
        paths.join(paths.dirname(Platform.resolvedExecutable), '..'),
      );
      expect(paths.isWithin(contents, manifestPath!), isTrue);
      final manifest =
          jsonDecode(await File(manifestPath).readAsString()) as Map;
      final driver = paths.normalize(
        paths.join(
          paths.dirname(manifestPath),
          (manifest['ICD'] as Map)['library_path'] as String,
        ),
      );
      expect(paths.isWithin(contents, driver), isTrue);
      expect(await File(driver).exists(), isTrue);
      const fixtures = String.fromEnvironment('NATIVE_DECODER_FIXTURES');
      final frame = await HdrDecoder().decode(
        '$fixtures/hdr_dovi_p81.hevc',
        DecodeRequest(),
      );
      expect(frame.width, 384);
      expect(frame.height, 192);
      expect(
        ByteData.sublistView(frame.pixels).getFloat32(383 * 16, Endian.little),
        greaterThan(1),
      );
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
