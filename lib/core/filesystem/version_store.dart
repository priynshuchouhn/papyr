import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../models/document_manifest.dart';
import '../utils/ids.dart';
import 'app_paths.dart';
import 'atomic_file.dart';
import 'document_store.dart';

final _log = Logger('Versions');

/// One saved version of a document.
class VersionInfo {
  const VersionInfo({
    required this.id,
    required this.createdAt,
    required this.title,
    required this.pageCount,
    this.label,
    this.thumbnail,
  });

  final String id;
  final DateTime createdAt;

  /// Document title when the version was taken.
  final String title;
  final int pageCount;

  /// A name the user gave it, or why it was taken ("Before restoring").
  /// Versions with a label are never thinned out automatically.
  final String? label;

  /// Preview of the first page, if there was one.
  final File? thumbnail;

  bool get isAutomatic => label == null;
}

/// Snapshots of documents, kept beside the library:
///
///     versions/<docId>/<versionId>/version.json   written last: marks it complete
///     versions/<docId>/<versionId>/document.json, note.md, thumbnail.png
///     versions/<docId>/<versionId>/pages/*.json   ink and items (not the OCR cache)
///     versions/<docId>/assets/<name>              images, shared by all versions
///
/// Images are named by their content, so a shared pool stores each once.
/// An imported PDF never changes after import, so it is not copied.
class VersionStore {
  VersionStore(this._paths, this._store, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final AppPaths _paths;
  final DocumentStore _store;
  final DateTime Function() _now;

  /// Automatic versions are kept for every [_keepAllFor], then one a day
  /// for [_keepDailyFor]; at most [_maxAutomatic] in all.
  static const _keepAllFor = Duration(hours: 24);
  static const _keepDailyFor = Duration(days: 30);
  static const _maxAutomatic = 60;

  final _locks = <String, Future<void>>{};

  Directory _root(String docId) => Directory(p.join(_paths.versionsDir.path, docId));
  Directory _dir(String docId, String versionId) => Directory(p.join(_root(docId).path, versionId));
  Directory _pool(String docId) => Directory(p.join(_root(docId).path, 'assets'));
  File _info(String docId, String versionId) => File(p.join(_dir(docId, versionId).path, 'version.json'));

  /// Runs [action] after any other version work on [docId] has finished.
  Future<T> _serial<T>(String docId, Future<T> Function() action) {
    final before = _locks[docId] ?? Future<void>.value();
    final run = before.then((_) => action());
    final done = run.then<void>((_) {}, onError: (_) {});
    _locks[docId] = done;
    unawaited(done.whenComplete(() => identical(_locks[docId], done) ? _locks.remove(docId) : null));
    return run;
  }

  // ------------------------------------------------------------------ read

  /// Versions of [docId], newest first.
  Future<List<VersionInfo>> list(String docId) async {
    final root = _root(docId);
    if (!await root.exists()) return const [];
    final out = <VersionInfo>[];
    await for (final entry in root.list()) {
      if (entry is! Directory || p.basename(entry.path) == 'assets') continue;
      final info = await _read(docId, p.basename(entry.path));
      if (info != null) out.add(info);
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  Future<VersionInfo?> _read(String docId, String versionId) async {
    try {
      final json = jsonDecode(await _info(docId, versionId).readAsString()) as Map<String, Object?>;
      final thumb = File(p.join(_dir(docId, versionId).path, 'thumbnail.png'));
      return VersionInfo(
        id: versionId,
        createdAt: DateTime.fromMillisecondsSinceEpoch((json['createdAt']! as num).toInt()),
        title: json['title'] as String? ?? '',
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
        label: json['label'] as String?,
        thumbnail: await thumb.exists() ? thumb : null,
      );
    } catch (_) {
      return null; // incomplete (no version.json yet) or damaged
    }
  }

  Future<Map<String, Object?>?> _readJson(String docId, String versionId) async {
    try {
      return jsonDecode(await _info(docId, versionId).readAsString()) as Map<String, Object?>;
    } catch (_) {
      return null;
    }
  }

  // ----------------------------------------------------------------- write

  /// The files a version holds, relative to the document folder.
  Future<List<String>> _contentFiles(String docId) async {
    final dir = _store.dir(docId);
    final files = <String>[];
    for (final name in ['document.json', 'note.md', 'thumbnail.png']) {
      if (await File(p.join(dir.path, name)).exists()) files.add(name);
    }
    final pages = Directory(p.join(dir.path, 'pages'));
    if (await pages.exists()) {
      await for (final f in pages.list()) {
        final name = p.basename(f.path);
        if (f is File && name.endsWith('.json') && !name.endsWith('.ocr.json')) files.add('pages/$name');
      }
    }
    files.sort();
    return files;
  }

  /// A cheap summary of the document's current files (names, sizes, times),
  /// to skip versions identical to the last one.
  Future<String> _fingerprint(String docId, List<String> files, List<String> assets) async {
    final dir = _store.dir(docId);
    final parts = <String>[];
    for (final f in files) {
      if (f == 'thumbnail.png') continue;
      final stat = await File(p.join(dir.path, f)).stat();
      parts.add('$f:${stat.size}:${stat.modified.microsecondsSinceEpoch}');
    }
    return [...parts, ...assets].join('|');
  }

  /// Saves the document as it is on disk now. Unless [label] is given, does
  /// nothing when nothing changed since the newest version. The caller makes
  /// sure no save is half-way through.
  Future<VersionInfo?> snapshot(String docId, {String? label}) => _serial(docId, () => _snapshot(docId, label: label));

  Future<VersionInfo?> _snapshot(String docId, {String? label}) async {
    if (!await _store.exists(docId)) return null;
    final files = await _contentFiles(docId);
    final assetsDir = _store.assetsDir(docId);
    final assets = <String>[
      if (await assetsDir.exists())
        await for (final f in assetsDir.list())
          if (f is File && !f.path.endsWith('.tmp')) p.basename(f.path),
    ]..sort();
    final fingerprint = await _fingerprint(docId, files, assets);
    final existing = await list(docId);
    if (label == null && existing.isNotEmpty) {
      final newest = await _readJson(docId, existing.first.id);
      if (newest?['fingerprint'] == fingerprint) return null;
    }

    final manifest = await _store.readManifest(docId);
    final id = newId();
    final target = _dir(docId, id);
    try {
      await target.create(recursive: true);
      final source = _store.dir(docId);
      for (final f in files) {
        final to = File(p.join(target.path, f));
        await to.parent.create(recursive: true);
        await File(p.join(source.path, f)).copy(to.path);
      }
      final pool = _pool(docId);
      await pool.create(recursive: true);
      for (final a in assets) {
        final to = File(p.join(pool.path, a));
        if (!await to.exists()) await AtomicFile.writeBytes(to, await _store.assetFile(docId, a).readAsBytes());
      }
      final now = _now();
      await AtomicFile.writeString(
        _info(docId, id),
        jsonEncode({
          'schema': 1,
          'createdAt': now.millisecondsSinceEpoch,
          'title': manifest.title,
          'pageCount': manifest.pages.length,
          'label': ?label,
          'fingerprint': fingerprint,
          'assets': assets,
        }),
      );
      await _prune(docId);
      return await _read(docId, id);
    } catch (e, st) {
      _log.warning('Could not save a version of $docId', e, st);
      if (await target.exists()) await target.delete(recursive: true);
      return null;
    }
  }

  /// Thins out automatic versions and removes images no version uses.
  Future<void> _prune(String docId) async {
    final now = _now();
    final all = await list(docId);
    final keep = <String>{};
    final days = <String>{};
    var automatic = 0;
    for (final v in all) {
      if (!v.isAutomatic) {
        keep.add(v.id);
        continue;
      }
      final age = now.difference(v.createdAt);
      final day = '${v.createdAt.year}-${v.createdAt.month}-${v.createdAt.day}';
      final wanted = age <= _keepAllFor || (age <= _keepDailyFor && days.add(day));
      if (wanted && automatic < _maxAutomatic) {
        keep.add(v.id);
        automatic++;
        days.add(day);
      }
    }
    final root = _root(docId);
    await for (final entry in root.list()) {
      final name = p.basename(entry.path);
      if (entry is Directory && name != 'assets' && !keep.contains(name)) await entry.delete(recursive: true);
    }
    final used = <String>{};
    for (final id in keep) {
      final assets = (await _readJson(docId, id))?['assets'];
      if (assets is List) used.addAll(assets.whereType<String>());
    }
    final pool = _pool(docId);
    if (await pool.exists()) {
      await for (final f in pool.list()) {
        if (f is File && !used.contains(p.basename(f.path))) await f.delete();
      }
    }
  }

  Future<void> delete(String docId, String versionId) => _serial(docId, () async {
    final dir = _dir(docId, versionId);
    if (await dir.exists()) await dir.delete(recursive: true);
    await _prune(docId);
  });

  Future<void> deleteAll(String docId) => _serial(docId, () async {
    final root = _root(docId);
    if (await root.exists()) await root.delete(recursive: true);
  });

  // --------------------------------------------------------------- restore

  /// Writes version [versionId] into the document folder of [targetId]
  /// (the same document, or a new one), returning its manifest re-keyed to
  /// [targetId]. The document must not be open.
  Future<DocumentManifest> writeInto(String docId, String versionId, String targetId) => _serial(docId, () async {
    final json = await _readJson(docId, versionId);
    if (json == null) throw StateError('Version $versionId of $docId is missing or damaged');
    final from = _dir(docId, versionId);
    final to = _store.dir(targetId);
    // Pages are replaced wholesale (dropping the OCR cache with them:
    // handwriting is read again for the restored pages).
    final pages = Directory(p.join(to.path, 'pages'));
    if (await pages.exists()) await pages.delete(recursive: true);
    await pages.create(recursive: true);
    final fromPages = Directory(p.join(from.path, 'pages'));
    if (await fromPages.exists()) {
      await for (final f in fromPages.list()) {
        if (f is File) await f.copy(p.join(pages.path, p.basename(f.path)));
      }
    }
    for (final name in ['note.md', 'thumbnail.png']) {
      final f = File(p.join(from.path, name));
      if (await f.exists()) await AtomicFile.writeBytes(File(p.join(to.path, name)), await f.readAsBytes());
    }
    final assets = (json['assets'] as List?)?.whereType<String>() ?? const <String>[];
    for (final a in assets) {
      final target = _store.assetFile(targetId, a);
      final source = File(p.join(_pool(docId).path, a));
      if (!await target.exists() && await source.exists()) {
        await AtomicFile.writeBytes(target, await source.readAsBytes());
      }
    }
    final raw = jsonDecode(await File(p.join(from.path, 'document.json')).readAsString()) as Map<String, Object?>;
    return DocumentManifest.fromJson({...raw, 'id': targetId});
  });
}

/// When an open document gets a version: before its first save in a visit
/// (so the state it was opened in is kept), then at most every [interval]
/// while it is being saved, and once more when it is closed.
class VersionTimer {
  VersionTimer(this._store, this.documentId, {this.interval = const Duration(minutes: 10)});

  final VersionStore _store;
  final String documentId;
  final Duration interval;

  bool _saved = false;
  DateTime? _last;

  Future<void> beforeSave() async {
    if (_saved) return;
    _saved = true;
    await _take();
  }

  Future<void> afterSave() async {
    final last = _last;
    if (last == null || DateTime.now().difference(last) >= interval) await _take();
  }

  Future<void> closed() async {
    if (_saved) await _take();
  }

  /// A version the user asked for, under [label].
  Future<void> named(String label) => _store.snapshot(documentId, label: label);

  Future<void> _take() async {
    _last = DateTime.now();
    try {
      await _store.snapshot(documentId);
    } catch (e, st) {
      _log.warning('Could not save a version of $documentId', e, st);
    }
  }
}
