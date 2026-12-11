import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

void main(List<String> args) {
  final timer = Stopwatch()..start();
  final process = Process.runSync(args[0], [
    'decode',
    args[1],
    '2048',
    '2048',
  ], stdoutEncoding: null);
  if (process.exitCode != 0) throw StateError('${process.stderr}');
  final helperMs = timer.elapsedMicroseconds / 1000;
  final bytes = process.stdout as Uint8List;
  final end = bytes.indexOf(10);
  final fields = ascii.decode(bytes.sublist(0, end)).split(' ');
  final width = int.parse(fields[1]), height = int.parse(fields[2]);
  for (var round = 0; round < 6; round++) {
    for (final mode in ['pixels', 'rows']) {
      timer.reset();
      late img.Image image;
      if (mode == 'pixels') {
        image = img.Image(
          width: width,
          height: height,
          format: img.Format.uint16,
        );
        final data = ByteData.sublistView(bytes, end + 1);
        for (final p in image) {
          final offset = (p.y * width + p.x) * 6;
          p.setRgb(
            data.getUint16(offset, Endian.little),
            data.getUint16(offset + 2, Endian.little),
            data.getUint16(offset + 4, Endian.little),
          );
        }
      } else {
        image = img.Image.fromBytes(
          width: width,
          height: height,
          bytes: bytes.buffer,
          bytesOffset: bytes.offsetInBytes + end + 1,
          format: img.Format.uint16,
          numChannels: 3,
        );
      }
      final copyMs = timer.elapsedMicroseconds / 1000;
      for (final level in [6, 1, 0]) {
        timer.reset();
        final encoded = img.encodePng(image, level: level);
        stdout.writeln(
          jsonEncode({
            'round': round,
            'copy': mode,
            'level': level,
            'helperMs': helperMs,
            'copyMs': copyMs,
            'pngMs': timer.elapsedMicroseconds / 1000,
            'bytes': encoded.length,
            'width': width,
            'height': height,
          }),
        );
      }
    }
  }
}
