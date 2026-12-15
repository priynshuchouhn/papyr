import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../core/errors/app_exception.dart';
import '../../core/filesystem/app_paths.dart';
import '../../core/filesystem/document_store.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/library_models.dart';
import '../../core/utils/ids.dart';
import '../library/data/library_repository.dart';
import '../search/search_repository.dart';

final _log = Logger('Backup');

class RestoreSummary {
  const RestoreSummary({required this.documents, required this.folders});
  final int documents;
  final int folders;
}

/// Full-library backup to a single `.papyrbackup` (zip) file, and merge restore.
///
/// Layout: `manifest.json` (folders, document rows, search text) plus
/// `documents/<id>/…` copied verbatim.
class BackupService {
  BackupService(this._paths, this._store, this._library, this._search);

  final AppPaths _paths;
  final DocumentStore _store;
  final LibraryRepository _library;
  final SearchRepository _search;

  static const format = 'papyr-backup';
  static const version = 1;
  static const extension = 'papyrbackup';

  /// Ids are used in file paths; never trust them from a file.
  static final _safeId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  Future<File> createBackup() async {
    final folders = await _library.allFolders();
    final docs = await _library.allDocuments();
    final manifest = {
      'format': format,
      'version': version,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'folders': [for (final f in folders) _folderJson(f)],
      'documents': [
        for (final d in docs)
          {..._documentJson(d), 'searchBody': await _search.bodyOf(d.id), 'pageText': await _search.pageTextOf(d.id)},
      ],
    };
    final entries = <(String, String)>[];
    for (final d in docs) {
      final dir = _store.dir(d.id);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.endsWith('.tmp') || name.contains('.corrupt-')) continue;
        final rel = p.relative(entity.path, from: _paths.documentsDir.path);
        entries.add((entity.path, 'documents/${p.split(rel).join('/')}'));
      }
    }
    await _paths.tempDir.create(recursive: true);
    final out = File(p.join(_paths.tempDir.path, 'backup-${newId()}.$extension'));
    final manifestJson = jsonEncode(manifest);
    final outPath = out.path;
    await Isolate.run(() async {
      final encoder = ZipFileEncoder()..create(outPath);
      encoder.addArchiveFile(ArchiveFile.string('manifest.json', manifestJson));
      for (final (path, name) in entries) {
        await encoder.addFile(File(path), name);
      }
      await encoder.close();
    });
    _log.info('Backup created with ${docs.length} documents');
    return out;
  }

  /// Restores a backup. Documents and folders in the backup replace those with
  /// the same id; everything else is left untouched.
  Future<RestoreSummary> restore(File backup) async {
    final staging = Directory(p.join(_paths.tempDir.path, 'restore-${newId()}'));
    try {
      await _extractSafely(backup, staging);
      final manifestFile = File(p.join(staging.path, 'manifest.json'));
      if (!await manifestFile.exists()) throw const ImportValidationException('This is not a Papyr backup.');
      final manifest = jsonDecode(await manifestFile.readAsString());
      if (manifest is! Map || manifest['format'] != format) {
        throw const ImportValidationException('This is not a Papyr backup.');
      }
      if ((manifest['version'] as num? ?? 0) > version) {
        throw const ImportValidationException('This backup was made by a newer version of Papyr.');
      }

      final folders = [for (final f in manifest['folders'] as List) _folderFromJson((f as Map).cast())];
      // Insert parents before children so foreign keys hold.
      final byId = {for (final f in folders) f.id: f};
      int depth(Folder f) {
        var d = 0;
        String? cursor = f.parentId;
        while (cursor != null && d < 64) {
          d++;
          cursor = byId[cursor]?.parentId;
        }
        return d;
      }

      folders.sort((a, b) => depth(a).compareTo(depth(b)));
      for (final f in folders) {
        await _library.upsertFolder(f);
        await _search.indexFolder(f.id, f.name);
      }

      var restoredDocs = 0;
      for (final raw in manifest['documents'] as List) {
        final json = (raw as Map).cast<String, Object?>();
        final doc = _documentFromJson(json);
        if (!_safeId.hasMatch(doc.id)) {
          _log.warning('Skipping document with invalid id in backup');
          continue;
        }
        final source = Directory(p.join(staging.path, 'documents', doc.id));
        if (!await source.exists()) {
          _log.warning('Backup has no files for ${doc.id}; skipped');
          continue;
        }
        final target = _store.dir(doc.id);
        if (await target.exists()) await target.delete(recursive: true);
        await _copyDirectory(source, target);
        await _library.upsertDocument(doc);
        await _search.indexDocument(doc.id, title: doc.title, body: json['searchBody'] as String? ?? '');
        await _search.indexPageText(doc.id, title: doc.title, text: json['pageText'] as String? ?? '');
        restoredDocs++;
      }
      return RestoreSummary(documents: restoredDocs, folders: folders.length);
    } on AppException {
      rethrow;
    } catch (e, st) {
      _log.severe('Restore failed', e, st);
      throw ImportValidationException('The backup could not be restored. The file may be damaged.', cause: e);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  /// Extracts in an isolate, rejecting entries that would escape [target].
  static Future<void> _extractSafely(File zip, Directory target) async {
    final zipPath = zip.path, root = target.path;
    await Isolate.run(() async {
      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        final base = p.normalize(p.absolute(root));
        for (final file in archive) {
          final name = file.name.replaceAll('\\', '/');
          if (name.startsWith('/') || name.split('/').contains('..')) {
            throw const FormatException('Unsafe path in archive');
          }
          final dest = p.normalize(p.join(base, name));
          if (!p.isWithin(base, dest)) throw const FormatException('Unsafe path in archive');
          if (!file.isFile) {
            await Directory(dest).create(recursive: true);
            continue;
          }
          await Directory(p.dirname(dest)).create(recursive: true);
          final out = OutputFileStream(dest);
          file.writeContent(out);
          await out.close();
        }
      } finally {
        await input.close();
      }
    });
  }

  static Future<void> _copyDirectory(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final entity in from.list(recursive: true)) {
      final rel = p.relative(entity.path, from: from.path);
      final dest = p.join(to.path, rel);
      if (entity is Directory) {
        await Directory(dest).create(recursive: true);
      } else if (entity is File) {
        await Directory(p.dirname(dest)).create(recursive: true);
        await entity.copy(dest);
      }
    }
  }

  static Map<String, Object?> _folderJson(Folder f) => {
    'id': f.id,
    'name': f.name,
    'parentId': f.parentId,
    'createdAt': f.createdAt.millisecondsSinceEpoch,
    'updatedAt': f.updatedAt.millisecondsSinceEpoch,
  };

  static Folder _folderFromJson(Map<String, Object?> j) => Folder(
    id: j['id']! as String,
    name: j['name']! as String,
    parentId: j['parentId'] as String?,
    createdAt: DateTime.fromMillisecondsSinceEpoch((j['createdAt']! as num).toInt()),
    updatedAt: DateTime.fromMillisecondsSinceEpoch((j['updatedAt']! as num).toInt()),
  );

  static Map<String, Object?> _documentJson(LibraryDocument d) => {
    'id': d.id,
    'title': d.title,
    'kind': d.kind.name,
    'folderId': d.folderId,
    'isFavorite': d.isFavorite,
    'pageCount': d.pageCount,
    'excerpt': d.excerpt,
    'createdAt': d.createdAt.millisecondsSinceEpoch,
    'updatedAt': d.updatedAt.millisecondsSinceEpoch,
    'openedAt': d.openedAt?.millisecondsSinceEpoch,
    'trashedAt': d.trashedAt?.millisecondsSinceEpoch,
  };

  static LibraryDocument _documentFromJson(Map<String, Object?> j) {
    DateTime? at(String k) => j[k] == null ? null : DateTime.fromMillisecondsSinceEpoch((j[k]! as num).toInt());
    return LibraryDocument(
      id: j['id']! as String,
      title: j['title']! as String,
      kind: DocumentKind.values.byName(j['kind']! as String),
      folderId: j['folderId'] as String?,
      isFavorite: j['isFavorite'] == true,
      pageCount: (j['pageCount'] as num?)?.toInt() ?? 0,
      excerpt: j['excerpt'] as String? ?? '',
      createdAt: at('createdAt')!,
      updatedAt: at('updatedAt')!,
      openedAt: at('openedAt'),
      trashedAt: at('trashedAt'),
    );
  }
}
