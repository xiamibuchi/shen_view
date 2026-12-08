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
        final name = entry.name;
        if (name.isEmpty ||
            name == '.' ||
            name == '..' ||
            paths.basename(name) != name) {
          throw StateError('The shared image has an invalid file name');
        }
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
