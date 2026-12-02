import 'dart:io';

import 'package:flutter/services.dart';

import 'file_association_formats.dart';
export 'file_association_formats.dart';

class FileAssociationState {
  const FileAssociationState({
    required this.mode,
    required this.registered,
    required this.defaults,
  });

  final String mode;
  final Set<String> registered;
  final Set<String> defaults;
  bool get isPackaged => mode == 'msix';
  bool get isMacOS => mode == 'macos';
}

class FileAssociationService {
  const FileAssociationService({this.platform});
  final TargetPlatform? platform;
  bool get _mac =>
      platform == null ? Platform.isMacOS : platform == TargetPlatform.macOS;
  bool get isMacOS => _mac;
  static const channel = MethodChannel('shenview/file_associations');
  static const macChannel = MethodChannel('shenview/mac_integration');
  bool get isSupported =>
      _mac ||
      (platform == null
          ? Platform.isWindows
          : platform == TargetPlatform.windows);

  Future<FileAssociationState> read() async {
    final data = await (_mac ? macChannel : channel)
        .invokeMapMethod<String, dynamic>(
          _mac ? 'associations' : 'read',
          FileAssociationFormats.all.toList(),
        );
    if (data == null) throw StateError('No file association state');
    final extensions = Map<Object?, Object?>.from(data['extensions'] as Map);
    final registered = <String>{};
    final defaults = <String>{};
    for (final entry in extensions.entries) {
      final state = Map<Object?, Object?>.from(entry.value as Map);
      if (state['registered'] == true) registered.add(entry.key as String);
      if (state['isDefault'] == true) defaults.add(entry.key as String);
    }
    return FileAssociationState(
      mode: data['mode'] as String,
      registered: registered,
      defaults: defaults,
    );
  }

  Future<void> update(Set<String> selected) async {
    if (!FileAssociationFormats.all.containsAll(selected)) {
      throw ArgumentError.value(selected, 'selected', 'Unsupported file type');
    }
    await (_mac ? macChannel : channel).invokeMethod<void>(
      _mac ? 'setDefaults' : 'update',
      selected.toList()..sort(),
    );
  }

  Future<void> openSettings() => channel.invokeMethod<void>('openSettings');
}
