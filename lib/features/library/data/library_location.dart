import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/app_paths.dart';
import '../../../core/filesystem/library_files.dart';
import '../../../core/services/folder_access.dart';
import '../../../core/utils/ids.dart';
import '../../settings/settings_repository.dart';

final _log = Logger('LibraryLocation');

/// A folder the library could move to, and what is already in it.
class LibraryTarget {
  const LibraryTarget(this.dir, {required this.documents, required this.hasLibrary});

  /// The library folder itself (a "Papyr Library" folder inside the one
  /// picked, unless the picked one already is a library).
  final Directory dir;

  /// Documents already there (from another device).
  final int documents;
  final bool hasLibrary;
}

/// Which folder holds the library, and moving it there.
class LibraryLocation {
  LibraryLocation(this.settings, this.access);

  final SettingsRepository settings;
  final FolderAccess access;

  static const markerName = 'papyr-library.json';
  static const folderName = 'Papyr Library';
  static const _key = 'libraryLocation';
  static const _pathKey = 'libraryLocationPath';

  /// The chosen folder's path as last seen, for messages.
  Future<String?> displayPath() => settings.readValue(_pathKey);

  /// The chosen library folder (null: the app's own folder), and whether a
  /// chosen folder could not be found (unplugged drive, revoked access).
  Future<({Directory? dir, bool missing})> resolve() async {
    final saved = await settings.readValue(_key);
    if (saved == null || saved.isEmpty) return (dir: null, missing: false);
    final path = await access.recall(saved);
    if (path == null) return (dir: null, missing: true);
    // Keep the bookmark fresh if the folder moved or the bookmark aged.
    try {
      final fresh = await access.remember(path);
      if (fresh != null && fresh != saved) await settings.writeValue(_key, fresh);
      await settings.writeValue(_pathKey, path);
    } on Object catch (e) {
      _log.fine('Could not refresh the library bookmark: $e');
    }
    return (dir: Directory(path), missing: false);
  }

  Future<void> choose(Directory dir) async {
    final remembered = await access.remember(dir.path);
    if (remembered == null) throw const StorageException('Papyr could not keep access to that folder.');
    await settings.writeValue(_key, remembered);
    await settings.writeValue(_pathKey, dir.path);
  }

  Future<void> useDefault() async {
    await settings.writeValue(_key, '');
    await settings.writeValue(_pathKey, '');
  }

  static bool _isLibrary(Directory d) =>
      File(p.join(d.path, markerName)).existsSync() || Directory(p.join(d.path, 'documents')).existsSync();

  /// Where the library would go in [picked].
  static Future<LibraryTarget> inspect(String picked) async {
    final chosen = Directory(picked);
    final nested = Directory(p.join(picked, folderName));
    final dir = _isLibrary(chosen) ? chosen : nested;
    final has = _isLibrary(dir);
    return LibraryTarget(dir, documents: has ? await countDocuments(dir) : 0, hasLibrary: has);
  }

  static Future<int> countDocuments(Directory libraryRoot) async {
    final docs = Directory(p.join(libraryRoot.path, 'documents'));
    if (!await docs.exists()) return 0;
    var n = 0;
    await for (final d in docs.list()) {
      if (d is Directory && await File(p.join(d.path, 'document.json')).exists()) n++;
    }
    return n;
  }

  /// Copies the documents and folders of [from] into [to], checking every
  /// copy. A document [to] already has is kept as it is there, unless ours
  /// was changed later, in which case ours is added beside it. Returns the
  /// ids of [from]'s documents that are now safely in [to].
  static Future<Set<String>> copyLibrary(
    AppPaths from,
    Directory to, {
    void Function(int done, int total)? onProgress,
  }) async {
    final target = AppPaths(from.root, library: to);
    await target.documentsDir.create(recursive: true);
    await target.foldersDir.create(recursive: true);
    final marker = File(p.join(to.path, markerName));
    if (!await marker.exists()) {
      await marker.writeAsString(
        jsonEncode({'format': 'papyr-library', 'version': 1, 'created': DateTime.now().toUtc().toIso8601String()}),
      );
    }

    final ids = <String>[];
    if (await from.documentsDir.exists()) {
      await for (final d in from.documentsDir.list()) {
        final id = p.basename(d.path);
        if (d is Directory && LibraryFiles.isPlainId(id) && await File(p.join(d.path, 'document.json')).exists()) {
          ids.add(id);
        }
      }
    }
    final copied = <String>{};
    for (final (i, id) in ids.indexed) {
      onProgress?.call(i, ids.length);
      var dest = target.documentDir(id);
      String? rename;
      if (await dest.exists()) {
        // Already there (this library was synced before). Keep theirs; if
        // ours was changed later, it goes in beside it as a copy.
        final ours = await _manifestOf(from.documentDir(id)), theirs = await _manifestOf(dest);
        if (ours == null || (theirs != null && !_newer(ours, theirs))) {
          copied.add(id);
          continue;
        }
        if (theirs != null) {
          final copyId = newId();
          dest = target.documentDir(copyId);
          rename = copyId;
        }
      }
      final part = Directory('${dest.path}.part-${newId()}');
      try {
        await _copyDir(from.documentDir(id), part);
        await _verify(from.documentDir(id), part);
        if (rename != null) {
          final manifest = File(p.join(part.path, 'document.json'));
          final json = (await _manifestOf(part))!;
          json['id'] = rename;
          json['title'] = '${json['title'] ?? 'Untitled'} (this device)';
          await manifest.writeAsString(jsonEncode(json));
        }
        await part.rename(dest.path);
        copied.add(id);
      } catch (e) {
        if (await part.exists()) await part.delete(recursive: true);
        throw StorageException('A document could not be copied to the new library folder.', cause: e);
      }
    }
    if (await from.foldersDir.exists()) {
      await for (final f in from.foldersDir.list()) {
        if (f is! File) continue;
        final dest = File(p.join(target.foldersDir.path, p.basename(f.path)));
        if (!await dest.exists()) await f.copy(dest.path);
      }
    }
    onProgress?.call(ids.length, ids.length);
    return copied;
  }

  /// Deletes this device's own copies of [ids] once they are safely in the
  /// new library folder.
  static Future<void> removeCopied(AppPaths from, Iterable<String> ids) async {
    for (final id in ids) {
      final d = from.documentDir(id);
      if (await d.exists()) await d.delete(recursive: true);
    }
  }

  static Future<Map<String, Object?>?> _manifestOf(Directory doc) async {
    try {
      final json = jsonDecode(await File(p.join(doc.path, 'document.json')).readAsString());
      return json is Map<String, Object?> ? json : null;
    } on Object {
      return null;
    }
  }

  static bool _newer(Map<String, Object?> a, Map<String, Object?> b) {
    final x = DateTime.tryParse('${a['updatedAt']}'), y = DateTime.tryParse('${b['updatedAt']}');
    return x != null && y != null && x.isAfter(y);
  }

  static Future<void> _copyDir(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final e in from.list(recursive: true, followLinks: false)) {
      final rel = p.relative(e.path, from: from.path);
      final dest = p.join(to.path, rel);
      if (e is Directory) {
        await Directory(dest).create(recursive: true);
      } else if (e is File) {
        await Directory(p.dirname(dest)).create(recursive: true);
        await e.copy(dest);
      }
    }
  }

  /// Every file of [from] is in [to] with the same size.
  static Future<void> _verify(Directory from, Directory to) async {
    await for (final e in from.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final copy = File(p.join(to.path, p.relative(e.path, from: from.path)));
      if (!await copy.exists() || await copy.length() != await e.length()) {
        throw StateError('Copy of ${e.path} is incomplete');
      }
    }
  }
}
