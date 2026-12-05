import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as imaging;
import 'package:shen_view/src/application/raw_developer.dart';

Uint8List bitmap(int width, int height) {
  final header = ascii.encode('FVRAW16 $width $height\n');
  final bytes = Uint8List(header.length + width * height * 6);
  bytes.setAll(0, header);
  final data = ByteData.sublistView(bytes, header.length);
  for (var offset = 0; offset < data.lengthInBytes; offset += 2) {
    data.setUint16(offset, (offset * 1237) & 65535, Endian.little);
  }
  return bytes;
}

void main() {
  test('uncompressed transfer preserves every RGB16 sample and sliced-buffer offset', () {
    final original = bitmap(7, 5);
    final storage = Uint8List(original.length + 7)..setAll(3, original);
    final sliced = Uint8List.sublistView(storage, 3, 3 + original.length);
    final image = imaging.decodePng(rawBitmapToPng((sliced, null, null)))!;
    expect(image.format, imaging.Format.uint16);
    expect((image.width, image.height), (7, 5));
    final data = ByteData.sublistView(original, original.indexOf(10) + 1);
    for (final pixel in image) {
      final offset = (pixel.y * image.width + pixel.x) * 6;
      expect(
        [pixel.r, pixel.g, pixel.b],
        [
          data.getUint16(offset, Endian.little),
          data.getUint16(offset + 2, Endian.little),
          data.getUint16(offset + 4, Endian.little),
        ],
      );
    }
  });

  test('target size keeps aspect ratio and 16-bit samples', () {
    final png = rawBitmapToPng((bitmap(12, 8), 6, 6));
    final image = imaging.decodePng(png)!;
    expect((image.width, image.height), (6, 4));
    expect(image.format, imaging.Format.uint16);
  });

  test('invalid, over-budget and truncated payloads are rejected', () {
    for (final bytes in [
      Uint8List.fromList(ascii.encode('FVRAW16 0 2\n')),
      Uint8List.fromList(ascii.encode('FVRAW16 100000 100000\n')),
      Uint8List.fromList(ascii.encode('FVRAW16 1 1\n')),
      Uint8List.fromList(ascii.encode('OTHER 1 1\n123456')),
    ]) {
      expect(() => rawBitmapToPng((bytes, null, null)), throwsFormatException);
    }
  });
}
