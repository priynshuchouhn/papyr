import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps access to a folder the user picked across launches. On macOS the
/// App Sandbox needs a security-scoped bookmark; elsewhere the path is enough.
abstract interface class FolderAccess {
  /// Something to store that brings the folder back later.
  Future<String?> remember(String path);

  /// The folder's current path (it may have moved), with access granted;
  /// null if it is gone or no longer allowed.
  Future<String?> recall(String remembered);
}

class NativeFolderAccess implements FolderAccess {
  const NativeFolderAccess();

  static const _channel = MethodChannel('papyr/window');

  /// Folders picked on macOS and iPad need a bookmark to stay reachable.
  static bool get _apple => Platform.isMacOS || Platform.isIOS;

  @override
  Future<String?> remember(String path) async {
    if (!_apple) return 'path:$path';
    final data = await _channel.invokeMethod<Uint8List>('bookmark', {'path': path});
    return data == null ? null : 'bookmark:${base64Encode(data)}';
  }

  @override
  Future<String?> recall(String remembered) async {
    if (remembered.startsWith('path:')) {
      final path = remembered.substring(5);
      return await Directory(path).exists() ? path : null;
    }
    if (!remembered.startsWith('bookmark:') || !_apple) return null;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('resolveBookmark', {
        'data': base64Decode(remembered.substring(9)),
      });
      final path = result?['path'];
      if (path is! String || !await Directory(path).exists()) return null;
      return path;
    } on Object {
      return null;
    }
  }
}

/// Paths only (tests).
class PlainFolderAccess implements FolderAccess {
  const PlainFolderAccess();
  @override
  Future<String?> remember(String path) async => 'path:$path';
  @override
  Future<String?> recall(String remembered) async {
    if (!remembered.startsWith('path:')) return null;
    final path = remembered.substring(5);
    return await Directory(path).exists() ? path : null;
  }
}
