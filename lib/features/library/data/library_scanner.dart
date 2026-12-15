import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../../core/filesystem/atomic_file.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/filesystem/library_files.dart';
import '../../../core/models/document_kind.dart';
import '../../../core/models/library_models.dart';
import '../../notes/markdown_syntax.dart';
import '../../pdf_viewer/pdf_import_service.dart';
import '../../search/handwriting_index.dart';
import '../../search/search_repository.dart';
import 'library_repository.dart';
import 'sync_conflicts.dart';

final _log = Logger('LibraryScanner');

/// What a scan changed.
class ScanResult {
  const ScanResult({this.added = const {}, this.changed = const {}, this.removed = const {}});

  /// Document ids new to this device, changed on disk, or gone.
  final Set<String> added;
  final Set<String> changed;
  final Set<String> removed;

  bool get isEmpty => added.isEmpty && changed.isEmpty && removed.isEmpty;
}

/// Brings the database in line with the library's files: documents,
/// folders, favourites and trash written by this or another device (when
/// the library is in a synced folder). The files are the truth; the
/// database is an index of them.
class LibraryScanner {
  LibraryScanner({
    required this.store,
    required this.library,
    required this.search,
    required this.stampsFile,
    this.handwriting = true,
    Future<String> Function(File pdf)? pdfText,
  }) : _pdfText = pdfText ?? PdfImportService.textOfFile;

  final DocumentStore store;
  final LibraryRepository library;
  final SearchRepository search;
  final bool handwriting;

  /// Local (never synced) record of what was last indexed.
  final File stampsFile;
  final Future<String> Function(File pdf) _pdfText;

  LibraryFiles get files => library.files;
  late final SyncConflicts _conflicts = SyncConflicts(store);

  Future<ScanResult>? _running;
  bool _again = false;

  /// Scans now, or once more after the scan already running.
  Future<ScanResult> scan() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    final run = _loop();
    _running = run;
    return run.whenComplete(() => _running = null);
  }

  Future<ScanResult> _loop() async {
    var result = await _scan();
    while (_again) {
      _again = false;
      final next = await _scan();
      result = ScanResult(
        added: {...result.added, ...next.added},
        changed: {...result.changed, ...next.changed},
        removed: {...result.removed, ...next.removed},
      );
    }
    return result;
  }

  Future<ScanResult> _scan() async {
    final folders = await _scanFolders();
    final stamps = await _readStamps();
    final added = <String>{}, changed = <String>{}, removed = <String>{};
    final rows = {for (final d in await library.allDocuments()) d.id: d};
    final present = <String>{};

    final root = store.paths.documentsDir;
    if (await root.exists()) {
      // Conflicting copies a sync service left become documents of their own.
      await for (final entity in root.list()) {
        final id = p.basename(entity.path);
        if (entity is Directory && LibraryFiles.isPlainId(id)) {
          try {
            await _conflicts.resolve(id);
          } catch (e, st) {
            _log.warning('Could not check $id for conflicting copies', e, st);
          }
        }
      }
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final id = p.basename(entity.path);
        if (!LibraryFiles.isPlainId(id)) continue;
        present.add(id);
        try {
          switch (await _scanDocument(id, rows[id], folders, stamps)) {
            case _Outcome.added:
              added.add(id);
            case _Outcome.changed:
              changed.add(id);
            case _Outcome.same:
          }
        } catch (e, st) {
          _log.warning('Could not scan document $id', e, st);
        }
      }
    }
    for (final id in rows.keys) {
      if (present.contains(id)) continue;
      await library.forgetDocument(id);
      stamps.remove(id);
      removed.add(id);
    }
    await _writeStamps(stamps);
    if (added.isNotEmpty || changed.isNotEmpty || removed.isNotEmpty) {
      _log.info('Scan: ${added.length} added, ${changed.length} changed, ${removed.length} removed');
    }
    return ScanResult(added: added, changed: changed, removed: removed);
  }

  /// Folder files into rows, parents before children. Returns the ids now known.
  Future<Set<String>> _scanFolders() async {
    final onDisk = await files.readFolders();
    final rows = {for (final f in await library.allFolders()) f.id: f};
    for (final id in rows.keys) {
      if (!onDisk.containsKey(id)) await library.forgetFolder(id);
    }
    final placed = <String>{};
    var pending = onDisk.values.toList();
    while (pending.isNotEmpty) {
      final next = <Folder>[];
      for (final f in pending) {
        final parent = f.parentId;
        if (parent != null && !placed.contains(parent) && onDisk.containsKey(parent)) {
          next.add(f); // after its parent
          continue;
        }
        // A parent that is not (yet) here: top level until it arrives.
        final fixed = parent != null && !onDisk.containsKey(parent)
            ? Folder(id: f.id, name: f.name, createdAt: f.createdAt, updatedAt: f.updatedAt)
            : f;
        if (rows[f.id] != fixed) {
          await library.upsertFolder(fixed, writeFile: false);
          await search.indexFolder(f.id, f.name);
        }
        placed.add(f.id);
      }
      if (next.length == pending.length) {
        // A loop of parents (two devices moved folders into each other).
        for (final f in next) {
          await library.upsertFolder(
            Folder(id: f.id, name: f.name, createdAt: f.createdAt, updatedAt: f.updatedAt),
            writeFile: false,
          );
          placed.add(f.id);
        }
        break;
      }
      pending = next;
    }
    return placed;
  }

  Future<_Outcome> _scanDocument(
    String id,
    LibraryDocument? row,
    Set<String> folders,
    Map<String, String> stamps,
  ) async {
    if (!await store.manifestFile(id).exists()) return _Outcome.same; // still arriving
    final manifest = await store.readManifest(id);
    final meta = await files.readMeta(id);
    if (meta == null && row != null) await files.writeMeta(id, LibraryRepository.metaOfDocument(row));

    final stamp = await _stamp(id);
    final old = stamps[id];
    stamps[id] = stamp.key;
    // First scan of an existing document: its index is already current.
    final contentChanged = row == null || (old != null && old != stamp.key);

    final folderId = meta != null ? meta.folderId : row?.folderId;
    final note = manifest.kind == DocumentKind.note && contentChanged ? await store.readNote(id) : null;
    final updated = DateTime.fromMillisecondsSinceEpoch(
      math.max(row?.updatedAt.millisecondsSinceEpoch ?? 0, contentChanged ? stamp.newest : 0),
    );
    final doc = LibraryDocument(
      id: id,
      title: manifest.title,
      kind: manifest.kind,
      folderId: folderId != null && folders.contains(folderId) ? folderId : null,
      isFavorite: meta?.favorite ?? row?.isFavorite ?? false,
      pageCount: manifest.kind == DocumentKind.note ? (row?.pageCount ?? 0) : manifest.pages.length,
      excerpt: note != null ? MarkdownSyntax.excerpt(note) : (row?.excerpt ?? ''),
      createdAt: manifest.createdAt,
      updatedAt: row == null ? manifest.updatedAt : updated,
      openedAt: row?.openedAt,
      trashedAt: meta != null ? meta.trashedAt : row?.trashedAt,
    );
    final rowChanged = row == null || !_same(row, doc);
    if (rowChanged) await library.upsertDocument(doc, writeFile: false);
    if (contentChanged) {
      await _index(id, doc, isNew: row == null, note: note);
    } else if (row.title != doc.title) {
      await search.updateTitle(id, doc.title);
    }
    if (row == null) return _Outcome.added;
    return rowChanged || contentChanged ? _Outcome.changed : _Outcome.same;
  }

  Future<void> _index(String id, LibraryDocument doc, {required bool isNew, String? note}) async {
    switch (doc.kind) {
      case DocumentKind.note:
        await search.indexDocument(id, title: doc.title, body: MarkdownSyntax.toPlainText(note ?? ''));
      case DocumentKind.pdf:
        if (isNew) {
          await search.indexDocument(id, title: doc.title, body: await _pdfText(store.sourcePdf(id)));
        } else {
          await search.updateTitle(id, doc.title);
        }
        await DocumentText.refresh(store, library, id, handwriting: handwriting);
      case DocumentKind.notebook:
        if (isNew) {
          await search.indexDocument(id, title: doc.title);
        } else {
          await search.updateTitle(id, doc.title);
        }
        await DocumentText.refresh(store, library, id, handwriting: handwriting);
    }
  }

  static bool _same(LibraryDocument a, LibraryDocument b) =>
      a.title == b.title &&
      a.kind == b.kind &&
      a.folderId == b.folderId &&
      a.isFavorite == b.isFavorite &&
      a.pageCount == b.pageCount &&
      a.excerpt == b.excerpt &&
      a.updatedAt == b.updatedAt &&
      a.trashedAt?.millisecondsSinceEpoch == b.trashedAt?.millisecondsSinceEpoch;

  /// When the searchable files of a document last changed: its manifest,
  /// note, PDF, and the text boxes and handwriting text of its pages.
  Future<({String key, int newest})> _stamp(String id) async {
    final times = <int>[];
    Future<void> add(File f) async {
      try {
        final s = await f.stat();
        if (s.type != FileSystemEntityType.notFound) times.add(s.modified.millisecondsSinceEpoch ^ s.size);
      } on FileSystemException {
        // gone while looking
      }
    }

    final mtimes = <int>[];
    for (final f in [store.manifestFile(id), store.noteFile(id), store.sourcePdf(id)]) {
      await add(f);
      if (await f.exists()) mtimes.add((await f.lastModified()).millisecondsSinceEpoch);
    }
    final pages = Directory(p.join(store.dir(id).path, 'pages'));
    if (await pages.exists()) {
      await for (final f in pages.list()) {
        if (f is File && (f.path.endsWith('.items.json') || f.path.endsWith('.ocr.json'))) {
          await add(f);
          mtimes.add((await f.lastModified()).millisecondsSinceEpoch);
        }
      }
    }
    times.sort();
    return (key: times.join('.').hashCode.toRadixString(36), newest: mtimes.fold(0, math.max));
  }

  Future<Map<String, String>> _readStamps() async {
    try {
      final json = jsonDecode(await stampsFile.readAsString());
      if (json is Map) {
        return {
          for (final e in json.entries)
            if (e.value is String) '${e.key}': e.value as String,
        };
      }
    } on Object {
      // first scan, or a damaged file: everything is treated as already indexed
    }
    return {};
  }

  Future<void> _writeStamps(Map<String, String> stamps) async {
    await stampsFile.parent.create(recursive: true);
    await AtomicFile.writeString(stampsFile, jsonEncode(stamps));
  }
}

enum _Outcome { added, changed, same }
