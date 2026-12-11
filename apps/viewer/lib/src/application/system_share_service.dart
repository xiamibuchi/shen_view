import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as paths;

import '../domain/image_entry.dart';

class SystemShareService {
  const SystemShareService();
  static const channel = MethodChannel('shenview/mac_integration');

  Future<bool> share(
    ImageEntry entry, {
    Offset anchor = const Offset(160, 44),
  }) async {
    final lease = await entry.acquireFile();
    Directory? directory;
    try {
      var file = lease.file;
      if (entry.source != null) {
        final rawName = entry.name;
        if (rawName.isEmpty ||
            rawName == '.' ||
            rawName == '..' ||
            paths.basename(rawName) != rawName) {
          throw StateError('The shared image has an invalid file name');
        }
        final name = _shareFileName(rawName);
        // The system picker and receivers use the URL's basename. Keep shared
        // cache files stable and isolate concurrent shares with the same name.
        directory = await Directory.systemTemp.createTemp('shenview-share-');
        file = await file.copy(paths.join(directory.path, name));
      }
      return await channel.invokeMethod<bool>('share', {
            'path': file.absolute.path,
            'x': anchor.dx,
            'y': anchor.dy,
          }) ??
          false;
    } finally {
      try {
        if (directory != null) await directory.delete(recursive: true);
      } finally {
        await lease.release();
      }
    }
  }
}

// Archive entries can contain characters Windows rejects as file names.
// Sanitizing keeps the temporary share copy valid on every platform.
String _shareFileName(String name) {
  final buffer = StringBuffer();
  for (final rune in name.runes) {
    final invalid =
        rune < 0x20 ||
        rune == 0x3C ||
        rune == 0x3E ||
        rune == 0x3A ||
        rune == 0x22 ||
        rune == 0x2F ||
        rune == 0x5C ||
        rune == 0x7C ||
        rune == 0x3F ||
        rune == 0x2A;
    buffer.writeCharCode(invalid ? 0x5F : rune);
  }
  var sanitized = buffer.toString();
  while (sanitized.isNotEmpty &&
      (sanitized.endsWith('.') || sanitized.endsWith(' '))) {
    sanitized = sanitized.substring(0, sanitized.length - 1);
  }
  return sanitized.isEmpty ? 'image' : sanitized;
}
