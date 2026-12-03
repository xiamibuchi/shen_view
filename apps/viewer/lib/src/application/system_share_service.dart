import 'package:flutter/services.dart';

import '../domain/image_entry.dart';

class SystemShareService {
  const SystemShareService();
  static const channel = MethodChannel('shenview/mac_integration');

  Future<bool> share(
    ImageEntry entry, {
    Offset anchor = const Offset(160, 44),
  }) async {
    final lease = await entry.acquireFile();
    try {
      return await channel.invokeMethod<bool>('share', {
            'path': lease.file.absolute.path,
            'x': anchor.dx,
            'y': anchor.dy,
          }) ??
          false;
    } finally {
      await lease.release();
    }
  }
}
