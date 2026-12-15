import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:pasteboard/pasteboard.dart';

final _log = Logger('Clipboard');

/// What can be pasted onto a page, read from the system clipboard.
sealed class ClipboardContent {
  const ClipboardContent();
}

/// Image files copied in Finder/Explorer, or image data (a screenshot, an
/// image copied in a browser or editor).
class ClipboardImages extends ClipboardContent {
  const ClipboardImages(this.images);
  final List<Uint8List> images;
}

class ClipboardText extends ClipboardContent {
  const ClipboardText(this.text);
  final String text;
}

/// Files were copied, but none of them is a readable image.
class ClipboardUnsupportedFiles extends ClipboardContent {
  const ClipboardUnsupportedFiles(this.names);
  final List<String> names;
}

/// The system clipboard, behind an interface so tests need no platform.
abstract interface class ClipboardService {
  /// Reads the clipboard; null when it holds nothing Papyr can paste.
  Future<ClipboardContent?> read();

  /// Puts a PNG on the clipboard (for pasting into other apps).
  Future<void> writeImage(Uint8List png);

  /// A number that changes whenever anything is copied, in any app; null
  /// where the platform does not offer one.
  Future<int?> changeCount();
}

class NativeClipboardService implements ClipboardService {
  const NativeClipboardService();

  static const _window = MethodChannel('papyr/window');

  @override
  Future<void> writeImage(Uint8List png) async {
    try {
      await Pasteboard.writeImage(png);
    } catch (e) {
      _log.warning('Could not put the image on the clipboard: $e');
    }
  }

  @override
  Future<int?> changeCount() async {
    if (!Platform.isMacOS && !Platform.isIOS) return null;
    try {
      return await _window.invokeMethod<int>('pasteboardChangeCount');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ClipboardContent?> read() async {
    // Files first: a file copied in Finder also puts its *icon* on the
    // clipboard as an image, which is not what the user means.
    final paths = await _try(Pasteboard.files) ?? const <String>[];
    if (paths.isNotEmpty) {
      final images = <Uint8List>[];
      for (final path in paths) {
        final bytes = await _readIfImage(File(path));
        if (bytes != null) images.add(bytes);
      }
      return images.isEmpty
          ? ClipboardUnsupportedFiles([for (final p in paths) p.split(Platform.pathSeparator).last])
          : ClipboardImages(images);
    }
    final image = await _try(() => Pasteboard.image);
    if (image != null && image.isNotEmpty) return ClipboardImages([image]);
    final text = (await _try(() => Clipboard.getData(Clipboard.kTextPlain)))?.text;
    if (text != null && text.trim().isNotEmpty) return ClipboardText(text);
    return null;
  }

  static Future<T?> _try<T>(Future<T> Function() read) async {
    try {
      return await read();
    } catch (e) {
      _log.warning('Clipboard read failed: $e');
      return null;
    }
  }
}

/// Reads [file] if it looks like an image (by extension; the content is
/// checked again when it is placed). Null for other files or on error.
Future<Uint8List?> _readIfImage(File file) async {
  final ext = file.path.split('.').last.toLowerCase();
  if (!imageFileExtensions.contains(ext)) return null;
  try {
    return await file.readAsBytes();
  } catch (e) {
    _log.warning('Could not read ${file.path}: $e');
    return null;
  }
}

/// Extensions of image files Papyr can place.
const imageFileExtensions = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'tif', 'tiff'];

/// Reads the image files of a drop. Files dragged from outside the app's
/// sandbox come with a security-scoped bookmark that must be opened first.
/// Returns the images read and the names of files that were skipped.
Future<(List<Uint8List>, List<String>)> readDroppedImages(List<DropItem> items) async {
  final images = <Uint8List>[];
  final skipped = <String>[];
  for (final item in items) {
    final bookmark = item.extraAppleBookmark ?? Uint8List(0);
    final scoped = Platform.isMacOS && bookmark.isNotEmpty
        ? await DesktopDrop.instance.startAccessingSecurityScopedResource(bookmark: bookmark)
        : false;
    try {
      final bytes = await _readIfImage(File(item.path));
      bytes == null ? skipped.add(item.name) : images.add(bytes);
    } finally {
      if (scoped) await DesktopDrop.instance.stopAccessingSecurityScopedResource(bookmark: bookmark);
    }
  }
  return (images, skipped);
}
