import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as imaging;
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/application/png_region_decoder.dart';
import 'package:shen_view/src/domain/image_resource_key.dart';

void main() {
  test(
    'large PNG preserves individual pixels in a deep two-dimensional crop',
    () async {
      final directory = Directory.systemTemp.createTempSync('shen-png-region-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/long.png');
      const width = 8192, height = 12000;
      final ihdr = ByteData(13)
        ..setUint32(0, width)
        ..setUint32(4, height)
        ..setUint8(8, 8);
      final compressed = BytesBuilder(copy: false);
      final encoder = ZLibEncoder(
        level: 1,
      ).startChunkedConversion(ByteConversionSink.withCallback(compressed.add));
      final even = Uint8List.fromList([
        0,
        for (var x = 0; x < width; x++) x.isEven ? 33 : 221,
      ]);
      final odd = Uint8List.fromList([
        0,
        for (var x = 0; x < width; x++) x.isEven ? 221 : 33,
      ]);
      for (var y = 0; y < height; y++) {
        encoder.add(y.isEven ? even : odd);
      }
      encoder.close();
      file.writeAsBytesSync([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        ..._chunk('IHDR', ihdr.buffer.asUint8List()),
        ..._chunk('sRGB', [0]),
        ..._chunk('IDAT', compressed.takeBytes()),
        ..._chunk('IEND', []),
      ]);
      const region = ImageRegion(
        left: 6001,
        top: 10400,
        width: 1024,
        height: 1024,
      );
      final result = await readPngRegion(
        file.path,
        region,
        1024,
        1024,
        DecodeRequest(),
      );
      final decoded = imaging.decodePng(result)!;
      expect((decoded.width, decoded.height), (1024, 1024));
      expect(
        [
          decoded.getPixel(0, 0).r,
          decoded.getPixel(1, 0).r,
          decoded.getPixel(0, 1).r,
        ],
        [221, 33, 33],
      );
      expect(String.fromCharCodes(result), contains('sRGB'));

      final request = DecodeRequest();
      final pending = readPngRegion(file.path, region, 1024, 1024, request);
      request.cancel();
      await expectLater(pending, throwsA(isA<DecodeCancelled>()));
    },
  );
}

List<int> _chunk(String type, List<int> bytes) {
  final data = [...type.codeUnits, ...bytes];
  return [
    ...(ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List(),
    ...data,
    ...(ByteData(4)..setUint32(0, getCrc32(data))).buffer.asUint8List(),
  ];
}
