import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../../core/filesystem/atomic_file.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/utils/ids.dart';

final _log = Logger('SyncConflicts');

/// When two computers change the same file before their sync service has
/// caught up, the service keeps both: the second under a new name, such as
/// `document 2.json` (iCloud Drive), `document (Ann's conflicted copy
/// 2026-01-02).json` (Dropbox), `document-LAPTOP.json` (OneDrive) or
/// `document (1).json` (Google Drive). Papyr turns each such set of files
/// into a separate document, "… (conflicted copy)", so both versions show
/// in the library and nothing is lost.
class SyncConflicts {
  SyncConflicts(this.store);

  final DocumentStore store;

  static const _topLevel = ['document.json', 'note.md', 'meta.json', 'source.pdf', 'thumbnail.png'];
  static const _pageExtensions = ['.items.json', '.ocr.json', '.json'];

  /// Files that only hold derived or minor data: their conflict copies are
  /// dropped instead of becoming documents.
  static bool _minor(String name) => name == 'meta.json' || name == 'thumbnail.png' || name.endsWith('.ocr.json');

  /// Turns the conflict files of document [id] into conflicted-copy
  /// documents. Returns the ids of the documents made.
  Future<List<String>> resolve(String id) async {
    final dir = store.dir(id);
    final groups = await _find(dir);
    if (groups.isEmpty) return const [];
    final made = <String>[];
    final allConflicts = {for (final g in groups.values) ...g.values.map((f) => f.path)};
    for (final MapEntry(key: suffix, value: files) in groups.entries) {
      if (files.keys.every(_minor)) {
        for (final f in files.values) {
          await _delete(f);
        }
        continue;
      }
      try {
        made.add(await _copyWith(id, files, skip: allConflicts, suffix: suffix));
        for (final f in files.values) {
          await _delete(f);
        }
      } catch (e, st) {
        _log.warning('Could not make a conflicted copy of $id', e, st);
      }
    }
    if (made.isNotEmpty) _log.info('Made conflicted copies of $id: $made');
    return made;
  }

  /// Conflict files under [dir], by the suffix the sync service added, then
  /// by the name of the file they are a copy of (relative to [dir]).
  Future<Map<String, Map<String, File>>> _find(Directory dir) async {
    final groups = <String, Map<String, File>>{};
    void add(String suffix, String known, File f) => (groups[suffix] ??= {})[known] = f;

    final pageIds = await _pageIds(dir);
    if (await dir.exists()) {
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (_topLevel.contains(name) || name.endsWith('.tmp')) continue;
        for (final known in _topLevel) {
          if (_suffixOf(name, known) case final suffix?) add(suffix, known, e);
        }
      }
    }
    final pages = Directory(p.join(dir.path, 'pages'));
    if (await pages.exists()) {
      await for (final e in pages.list()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (name.endsWith('.tmp')) continue;
        if (_pageExtensions.any(
          (ext) => name.endsWith(ext) && pageIds.contains(name.substring(0, name.length - ext.length)),
        )) {
          continue; // a page's own file
        }
        for (final id in pageIds) {
          for (final ext in _pageExtensions) {
            if (_suffixOf(name, '$id$ext') case final suffix?) add(suffix, 'pages/$id$ext', e);
          }
        }
      }
    }
    return groups;
  }

  /// The part a sync service put between the stem and extension of
  /// [known] to make [name], or null if [name] is not a copy of it.
  static String? _suffixOf(String name, String known) {
    final ext = _pageExtensions.firstWhere(known.endsWith, orElse: () => p.extension(known));
    final stem = known.substring(0, known.length - ext.length);
    if (name.length <= known.length || !name.startsWith(stem) || !name.endsWith(ext)) return null;
    final middle = name.substring(stem.length, name.length - ext.length);
    if (middle.contains('.') || !RegExp(r'^[ \-_(]').hasMatch(middle)) return null;
    return middle;
  }

  Future<Set<String>> _pageIds(Directory dir) async {
    try {
      final json = jsonDecode(await File(p.join(dir.path, 'document.json')).readAsString());
      final pages = (json as Map)['pages'] as List;
      return {for (final page in pages) (page as Map)['id'] as String};
    } on Object {
      return {};
    }
  }

  /// A copy of document [id] with [files] in place of the ones they copy.
  Future<String> _copyWith(
    String id,
    Map<String, File> files, {
    required Set<String> skip,
    required String suffix,
  }) async {
    final copyId = newId();
    final from = store.dir(id);
    final part = Directory('${store.dir(copyId).path}.part-${newId()}');
    try {
      await for (final e in from.list(recursive: true, followLinks: false)) {
        if (e is! File || skip.contains(e.path) || e.path.endsWith('.tmp')) continue;
        final rel = p.relative(e.path, from: from.path);
        if (rel == 'meta.json') continue; // written below
        final dest = File(p.join(part.path, rel));
        await dest.parent.create(recursive: true);
        await e.copy(dest.path);
      }
      for (final MapEntry(key: rel, value: f) in files.entries) {
        final dest = File(p.join(part.path, rel));
        await dest.parent.create(recursive: true);
        await f.copy(dest.path);
      }
      final manifestFile = File(p.join(part.path, 'document.json'));
      final json = jsonDecode(await manifestFile.readAsString()) as Map<String, Object?>;
      json['id'] = copyId;
      json['title'] = '${json['title'] ?? 'Untitled'} (conflicted copy)';
      await AtomicFile.writeString(manifestFile, jsonEncode(json));
      // Same folder and trash state as the original; not a favourite.
      final meta = File(p.join(from.path, 'meta.json'));
      if (await meta.exists()) {
        final m = jsonDecode(await meta.readAsString());
        if (m is Map) {
          m['favorite'] = false;
          await File(p.join(part.path, 'meta.json')).writeAsString(jsonEncode(m));
        }
      }
      await part.rename(store.dir(copyId).path);
      return copyId;
    } catch (_) {
      if (await part.exists()) await part.delete(recursive: true);
      rethrow;
    }
  }

  static Future<void> _delete(File f) async {
    try {
      await f.delete();
    } on FileSystemException {
      // already gone
    }
  }
}
