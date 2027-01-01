import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/image_resource_key.dart';
import 'decode_request.dart';

const _signature = [137, 80, 78, 71, 13, 10, 26, 10];

/// PNG scanlines depend on their predecessors. Keep two rows and the requested
/// output in memory, and stop inflating as soon as the crop is complete.
Future<Uint8List> readPngRegion(
  String path,
  ImageRegion region,
  int width,
  int height,
  DecodeRequest request,
) async {
  request.throwIfCancelled();
  final port = ReceivePort();
  final result = Completer<Uint8List>();
  Isolate? worker;
  var finished = false;
  void cancel() {
    if (!result.isCompleted) result.completeError(DecodeCancelled());
    worker?.kill(priority: Isolate.immediate);
  }

  final completion = result.future;
  final subscription = port.listen((message) {
    if (result.isCompleted) return;
    if (message is TransferableTypedData) {
      result.complete(message.materialize().asUint8List());
    } else {
      result.completeError(FormatException('PNG region: $message'));
    }
  });
  request.addCancelListener(cancel);
  try {
    unawaited(
      Isolate.spawn(
        _read,
        (port.sendPort, path, region, width, height),
        onError: port.sendPort,
        onExit: port.sendPort,
      ).then(
        (isolate) {
          worker = isolate;
          if (finished) isolate.kill(priority: Isolate.immediate);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    return await completion.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw DecodeTimedOut('PNG 区域解码超时。'),
    );
  } finally {
    finished = true;
    request.removeCancelListener(cancel);
    worker?.kill(priority: Isolate.immediate);
    await subscription.cancel();
    port.close();
  }
}

void _read((SendPort, String, ImageRegion, int, int) args) {
  final (reply, path, region, width, height) = args;
  final file = File(path).openSync();
  final Uint8List png;
  try {
    png = _crop(file, region, width, height);
  } finally {
    file.closeSync();
  }
  Isolate.exit(reply, TransferableTypedData.fromList([png]));
}

Uint8List _crop(
  RandomAccessFile file,
  ImageRegion region,
  int width,
  int height,
) {
  final signature = file.readSync(8);
  if (signature.length != 8 ||
      ByteData.sublistView(signature).getUint64(0) != 0x89504e470d0a1a0a) {
    throw const FormatException('Invalid PNG signature');
  }
  final length = file.lengthSync();
  final output = BytesBuilder(copy: false)..add(_signature);
  _Rows? rows;
  Sink<List<int>>? inflate;
  for (var at = 8; at + 12 <= length;) {
    final header = file.readSync(8);
    final size = ByteData.sublistView(header).getUint32(0);
    final type = String.fromCharCodes(header, 4);
    final end = at + 12 + size;
    if (end > length) throw const FormatException('Truncated PNG chunk');
    if (at == 8 && type == 'IHDR' && size == 13) {
      final ihdr = file.readSync(size);
      final data = ByteData.sublistView(ihdr);
      final sourceWidth = data.getUint32(0);
      final sourceHeight = data.getUint32(4);
      final depth = ihdr[8];
      final channels = switch (ihdr[9]) {
        0 || 3 => 1,
        2 => 3,
        4 => 2,
        6 => 4,
        _ => 0,
      };
      if (ihdr[10] != 0 ||
          ihdr[11] != 0 ||
          ihdr[12] != 0 ||
          channels == 0 ||
          !const {1, 2, 4, 8, 16}.contains(depth) ||
          depth < 8 && channels != 1 ||
          sourceWidth > 65536 ||
          sourceWidth * sourceHeight > 256 * 1024 * 1024 ||
          region.left < 0 ||
          region.top < 0 ||
          region.left + region.width > sourceWidth ||
          region.top + region.height > sourceHeight) {
        throw const FormatException('Unsupported PNG region');
      }
      rows = _Rows(sourceWidth, depth * channels, region, width, height);
      inflate = ZLibDecoder().startChunkedConversion(rows);
      data
        ..setUint32(0, width)
        ..setUint32(4, height);
      _chunk(output, 'IHDR', ihdr);
    } else if (type == 'IDAT' && rows != null) {
      for (var left = size; left > 0 && !rows.done;) {
        final bytes = file.readSync(math.min(left, 4096));
        inflate!.add(bytes);
        left -= bytes.length;
      }
      if (rows.done) {
        _chunk(output, 'IDAT', ZLibEncoder(level: 1).convert(rows.output));
        _chunk(output, 'IEND', const []);
        return output.takeBytes();
      }
    } else if (type == 'IEND' || type == 'acTL' || type == 'eXIf') {
      break;
    } else if (rows != null &&
        const {
          'PLTE',
          'tRNS',
          'iCCP',
          'cICP',
          'sRGB',
          'gAMA',
          'cHRM',
        }.contains(type)) {
      if (size + output.length > 4 * 1024 * 1024) {
        throw const FormatException('PNG metadata exceeds region budget');
      }
      output
        ..add(header)
        ..add(file.readSync(size + 4));
    }
    file.setPositionSync(end);
    at = end;
  }
  throw const FormatException('Incomplete or unsupported PNG region');
}

class _Rows implements Sink<List<int>> {
  _Rows(int sourceWidth, this.bits, this.region, this.width, this.height)
    : stride = (sourceWidth * bits + 7) ~/ 8,
      outputStride = (width * bits + 7) ~/ 8 + 1,
      pixelStride = math.max(1, bits ~/ 8) {
    _current = Uint8List(stride + 1);
    _previous = Uint8List(stride + 1);
    output = Uint8List(outputStride * height);
  }

  final int bits, width, height, stride, outputStride, pixelStride;
  final ImageRegion region;
  late Uint8List _current, _previous;
  late final Uint8List output;
  int _offset = 0, _row = 0, _written = 0;
  bool get done => _written == height;

  @override
  void add(List<int> bytes) {
    for (var at = 0; at < bytes.length && !done;) {
      final take = math.min(bytes.length - at, _current.length - _offset);
      _current.setRange(_offset, _offset + take, bytes, at);
      at += take;
      _offset += take;
      if (_offset != _current.length) continue;
      _unfilter();
      while (!done && _row == region.top + _written * region.height ~/ height) {
        _copyRow();
        _written++;
      }
      final previous = _previous;
      _previous = _current;
      _current = previous;
      _offset = 0;
      _row++;
    }
  }

  void _unfilter() {
    switch (_current[0]) {
      case 0:
        break;
      case 1:
        for (var i = pixelStride + 1; i <= stride; i++) {
          _current[i] += _current[i - pixelStride];
        }
      case 2:
        for (var i = 1; i <= stride; i++) {
          _current[i] += _previous[i];
        }
      case 3:
      case 4:
        final paeth = _current[0] == 4;
        for (var i = 1; i <= stride; i++) {
          final left = i > pixelStride ? _current[i - pixelStride] : 0;
          final above = _previous[i];
          final corner = i > pixelStride ? _previous[i - pixelStride] : 0;
          _current[i] += paeth
              ? _paeth(left, above, corner)
              : (left + above) ~/ 2;
        }
      default:
        throw const FormatException('Invalid PNG row filter');
    }
  }

  void _copyRow() {
    final start = _written * outputStride + 1;
    if (bits >= 8 && width == region.width) {
      output.setRange(
        start,
        start + width * pixelStride,
        _current,
        1 + region.left * pixelStride,
      );
      return;
    }
    for (var x = 0; x < width; x++) {
      final source = region.left + x * region.width ~/ width;
      if (bits >= 8) {
        output.setRange(
          start + x * pixelStride,
          start + (x + 1) * pixelStride,
          _current,
          1 + source * pixelStride,
        );
      } else {
        final bit = source * bits;
        final sample =
            (_current[1 + bit ~/ 8] >> (8 - bits - bit % 8)) &
            ((1 << bits) - 1);
        output[start + x * bits ~/ 8] |= sample << (8 - bits - x * bits % 8);
      }
    }
  }

  @override
  void close() {}
}

int _paeth(int left, int above, int corner) {
  final dl = (above - corner).abs();
  final da = (left - corner).abs();
  final dc = (left + above - 2 * corner).abs();
  return dl <= da && dl <= dc
      ? left
      : da <= dc
      ? above
      : corner;
}

final _crcTable = List.generate(256, (i) {
  var value = i;
  for (var bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ (value.isOdd ? 0xedb88320 : 0);
  }
  return value;
});

void _chunk(BytesBuilder png, String type, List<int> bytes) {
  final typeBytes = type.codeUnits;
  var crc = 0xffffffff;
  for (final values in [typeBytes, bytes]) {
    for (final byte in values) {
      crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
    }
  }
  png
    ..add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List())
    ..add(typeBytes)
    ..add(bytes)
    ..add((ByteData(4)..setUint32(0, crc ^ 0xffffffff)).buffer.asUint8List());
}
