import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:image/image.dart' as bitmap;
import 'package:shen_view/src/application/decode_scheduler.dart';
import 'package:shen_view/src/application/platform_image_decoder.dart';
import 'package:shen_view/src/application/decode_request.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real native pixels, metadata and cancelled queue recover', (
    tester,
  ) async {
    await windowManager.ensureInitialized();
    // Live integration tests only pump frames after the desktop window is visible.
    await windowManager.show();
    await tester.pumpWidget(const SizedBox());
    const fixtures = String.fromEnvironment('NATIVE_DECODER_FIXTURES');
    expect(
      fixtures,
      isNotEmpty,
      reason: 'Pass --dart-define=NATIVE_DECODER_FIXTURES=<absolute path>',
    );
    final decoder = PlatformImageDecoder();
    final formats = <String>[];
    for (final extension in ['png', 'jpg', 'bmp', 'tiff']) {
      final path = '$fixtures/format_static.$extension';
      final metadataRequest = DecodeRequest()
        ..updatePriority(DecodePriority.metadata);
      final metadata = await decoder.metadata(path, request: metadataRequest);
      expect(metadata?['width'], greaterThan(0));
      final pixels = await decoder.decode(
        path,
        targetWidth: 128,
        targetHeight: 128,
        request: DecodeRequest(),
      );
      expect(pixels, isNotNull, reason: extension);
      final image = await pixels!.toImage();
      try {
        expect(image.width, inInclusiveRange(1, 128));
        expect(image.height, inInclusiveRange(1, 128));
        final output = await image.toByteData();
        expect(output!.buffer.asUint8List().any((value) => value != 0), true);
        // The authored gradient runs dark to light from top to bottom. Nonzero
        // pixels alone cannot detect an upside-down native bitmap.
        const expected = [
          [42, 44, 50],
          [120, 80, 56],
          [198, 116, 62],
        ];
        for (var row = 0; row < expected.length; row++) {
          final y = (image.height * [0.125, 0.5, 0.875][row]).floor();
          final offset = (y * image.width + image.width ~/ 2) * 4;
          for (var channel = 0; channel < 3; channel++) {
            expect(
              output.getUint8(offset + channel),
              closeTo(expected[row][channel], 7),
              reason: '$extension row $row channel $channel',
            );
          }
        }
      } finally {
        image.dispose();
      }
      formats.add(extension);
    }

    if (Platform.isMacOS) {
      final source = await ui.instantiateImageCodec(
        await File('$fixtures/format_static.png').readAsBytes(),
        targetWidth: 128,
      );
      final reference = await source.getNextFrame();
      final raw = await reference.image.toByteData();
      final native = await decoder.decode(
        '$fixtures/format_static.png',
        targetWidth: 128,
        targetHeight: 128,
        preserveHdr: true,
        request: DecodeRequest(),
      );
      expect(native!.isFloat, isTrue);
      final floats = ByteData.sublistView(native.pixels);
      // The float/HDR and byte/SDR outputs must use the same row order.
      final top = floats.getFloat32((native.width ~/ 2) * 16, Endian.little);
      final bottom = floats.getFloat32(
        ((native.height - 1) * native.width + native.width ~/ 2) * 16,
        Endian.little,
      );
      expect(top, lessThan(bottom));
      expect(
        raw!.getUint8((reference.image.width ~/ 2) * 4),
        lessThan(
          raw.getUint8(
            ((reference.image.height - 1) * reference.image.width +
                    reference.image.width ~/ 2) *
                4,
          ),
        ),
      );
      reference.image.dispose();
      source.dispose();

      final directory = await Directory.systemTemp.createTemp(
        'native-orientation-',
      );
      try {
        for (var orientation = 1; orientation <= 8; orientation++) {
          final chart = bitmap.Image(width: 80, height: 48);
          for (var y = 0; y < chart.height; y++) {
            for (var x = 0; x < chart.width; x++) {
              chart.setPixelRgb(x, y, x < 40 ? 220 : 30, y < 24 ? 30 : 210, 60);
            }
          }
          chart.exif.imageIfd.orientation = orientation;
          final file = File('${directory.path}/orientation-$orientation.jpg');
          final encoded = bitmap.encodeJpg(chart, quality: 100);
          await file.writeAsBytes(encoded);
          final expected = bitmap.bakeOrientation(bitmap.decodeJpg(encoded)!);
          final decoded = await decoder.decode(
            file.path,
            request: DecodeRequest(),
          );
          expect(
            (decoded!.width, decoded.height),
            (expected.width, expected.height),
          );
          for (final x in [8, expected.width - 9]) {
            for (final y in [8, expected.height - 9]) {
              final color = expected.getPixel(x, y);
              final offset = (y * decoded.width + x) * 4;
              expect(
                decoded.pixels[offset],
                closeTo(color.r, 8),
                reason: 'orientation $orientation at $x,$y red',
              );
              expect(
                decoded.pixels[offset + 1],
                closeTo(color.g, 8),
                reason: 'orientation $orientation at $x,$y green',
              );
            }
          }
        }
      } finally {
        await directory.delete(recursive: true);
      }

      for (final extension in ['heic', 'heif']) {
        final path = '$fixtures/format_alpha.$extension';
        final native = await decoder.decode(path, request: DecodeRequest());
        final image = await native!.toImage();
        final temporary = await Directory.systemTemp.createTemp(
          'heif-reference-',
        );
        late final Uint8List referencePng;
        try {
          final referenceFile = File('${temporary.path}/reference.png');
          // sips uses Apple's image stack, matching the system viewer rather
          // than the optional libheif compatibility decoder.
          final result = await Process.run('/usr/bin/sips', [
            '-s',
            'format',
            'png',
            path,
            '--out',
            referenceFile.path,
          ]);
          expect(result.exitCode, 0, reason: result.stderr.toString());
          referencePng = await referenceFile.readAsBytes();
        } finally {
          await temporary.delete(recursive: true);
        }
        final codec = await ui.instantiateImageCodec(referencePng);
        final frame = await codec.getNextFrame();
        try {
          expect(
            (image.width, image.height),
            (frame.image.width, frame.image.height),
          );
          final actual = (await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          ))!;
          final reference = (await frame.image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          ))!;
          var checked = 0;
          for (var y = 16; y < image.height; y += 32) {
            for (var x = 16; x < image.width; x += 32) {
              final offset = (y * image.width + x) * 4;
              if (reference.getUint8(offset + 3) < 250) continue;
              for (var channel = 0; channel < 3; channel++) {
                expect(
                  actual.getUint8(offset + channel),
                  closeTo(reference.getUint8(offset + channel), 12),
                  reason: '$extension at $x,$y channel $channel',
                );
              }
              checked++;
            }
          }
          expect(checked, greaterThan(10));
          const capture = String.fromEnvironment('MACOS_ORIENTATION_CAPTURE');
          if (capture.isNotEmpty) {
            final output = Directory(capture)..createSync(recursive: true);
            final png = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File('${output.path}/format-alpha-$extension-native.png')
                .writeAsBytes(png.buffer.asUint8List());
            await File('${output.path}/format-alpha-$extension-reference.png')
                .writeAsBytes(referencePng);
          }
        } finally {
          image.dispose();
          frame.image.dispose();
          codec.dispose();
        }
      }
    }

    // Deliberately exercise the native queue directly. Production requests
    // additionally pass through the unchanged shared 2/1 task limit.
    final requests = List.generate(
      12,
      (_) => DecodeRequest()..updatePriority(DecodePriority.thumbnail),
    );
    final outcomes = <Future<bool>>[];
    for (final request in requests) {
      outcomes.add(
        decoder
            .decode(
              '$fixtures/format_static.tiff',
              targetWidth: 64,
              targetHeight: 64,
              request: request,
            )
            .then(
              (pixels) {
                expect(pixels, isNotNull);
                return true;
              },
              onError: (Object error) {
                expect(error, isA<DecodeCancelled>());
                return false;
              },
            ),
      );
    }
    for (var i = 0; i < requests.length; i++) {
      if (i % 3 == 0) {
        requests[i].cancel();
      } else if (i % 3 == 1) {
        requests[i].updatePriority(DecodePriority.foreground, distance: 0);
      }
    }
    final results = await Future.wait(outcomes);
    expect(results.where((value) => !value).length, 4);
    expect(results.where((value) => value).length, 8);
    final after = await decoder.decode(
      '$fixtures/format_static.png',
      targetWidth: 64,
      targetHeight: 64,
      request: DecodeRequest(),
    );
    expect(after, isNotNull);
    final report = <String, Object>{
      'platform': Platform.operatingSystem,
      'formats': formats,
      if (Platform.isMacOS) ...{
        'exifOrientationsCompared': 8,
        'heifSystemReferenceCompared': ['heic', 'heif'],
        'floatAndByteRowOrderMatched': true,
      },
      'cancelled': 4,
      'completed': 8,
      'recovered': true,
    };
    binding.reportData = report;
    final output = Directory.fromUri(
      Directory.current.uri.resolve('../../artifacts/main-image-priority'),
    )..createSync(recursive: true);
    File('${output.path}/native-channel.json')
        .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
