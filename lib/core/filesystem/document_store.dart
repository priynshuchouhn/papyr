import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../errors/app_exception.dart';
import '../models/document_manifest.dart';
import 'app_paths.dart';
import 'atomic_file.dart';

final _log = Logger('DocumentStore');

/// Filesystem access for document content. Knows file layout, not semantics:
/// page ink is exchanged as JSON maps so this layer stays independent of the
/// drawing engine.
class DocumentStore {
  DocumentStore(this.paths);

  final AppPaths paths;

  Directory dir(String docId) => paths.documentDir(docId);
  File manifestFile(String docId) => File(p.join(dir(docId).path, 'document.json'));
  File pageFile(String docId, String pageId) => File(p.join(dir(docId).path, 'pages', '$pageId.json'));
  File sourcePdf(String docId) => File(p.join(dir(docId).path, 'source.pdf'));
  File noteFile(String docId) => File(p.join(dir(docId).path, 'note.md'));
  File thumbnailFile(String docId) => File(p.join(dir(docId).path, 'thumbnail.png'));

  /// Images and text boxes of a page, kept apart from its ink so versions of
  /// Papyr without items still read the ink file.
  File itemsFile(String docId, String pageId) => File(p.join(dir(docId).path, 'pages', '$pageId.items.json'));

  /// Text recognised in a page's handwriting, for search (a cache: it can
  /// always be rebuilt from the ink).
  File ocrFile(String docId, String pageId) => File(p.join(dir(docId).path, 'pages', '$pageId.ocr.json'));

  Future<T?> readOcr<T>(String docId, String pageId, T Function(Map<String, Object?> json) decode) =>
      _readJson(ocrFile(docId, pageId), decode);

  Future<void> writeOcr(String docId, String pageId, Map<String, Object?> json) =>
      AtomicFile.writeString(ocrFile(docId, pageId), jsonEncode(json));

  /// Identifies the current state of a page's ink file (changes on every
  /// save), or 'none' when the page has no ink file.
  Future<String> inkStamp(String docId, String pageId) async {
    final stat = await pageFile(docId, pageId).stat();
    if (stat.type == FileSystemEntityType.notFound) return 'none';
    return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  }

  /// Images placed on pages, stored once and referenced by file name.
  /// Audio recordings of a document.
  File audioFile(String docId, String name) => File(p.join(dir(docId).path, 'audio', name));

  Directory assetsDir(String docId) => Directory(p.join(dir(docId).path, 'assets'));
  File assetFile(String docId, String name) => File(p.join(assetsDir(docId).path, name));

  /// Reads a page's items file and converts it with [decode] in a background
  /// isolate. Null when the page has no items; an unreadable file is moved
  /// aside, never overwritten.
  Future<T?> readItems<T>(String docId, String pageId, T Function(Map<String, Object?> json) decode) =>
      _readJson(itemsFile(docId, pageId), decode);

  /// Writes a page's items, or removes the file when [isEmpty].
  Future<void> writeItems<D>(
    String docId,
    String pageId,
    D data,
    Map<String, Object?> Function(D data) encode, {
    required bool isEmpty,
  }) async {
    final file = itemsFile(docId, pageId);
    if (isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    final path = file.path;
    await Isolate.run(() {
      AtomicFile.writeBytesSync(File(path), Uint8List.fromList(utf8.encode(jsonEncode(encode(data)))));
    });
  }

  /// Runs [extract] over every items file of a document in a background
  /// isolate; keyed by page id. Unreadable files are skipped.
  Future<Map<String, T>> readAllItems<T>(String docId, T Function(Map<String, Object?> json) extract) =>
      _readAllWithSuffix(docId, '.items.json', extract);

  /// Like [readAllItems], for the handwriting text files.
  Future<Map<String, T>> readAllOcr<T>(String docId, T Function(Map<String, Object?> json) extract) =>
      _readAllWithSuffix(docId, '.ocr.json', extract);

  Future<Map<String, T>> _readAllWithSuffix<T>(
    String docId,
    String suffix,
    T Function(Map<String, Object?> json) extract,
  ) async {
    final pagesDir = p.join(dir(docId).path, 'pages');
    return Isolate.run(() {
      final out = <String, T>{};
      final d = Directory(pagesDir);
      if (!d.existsSync()) return out;
      for (final f in d.listSync().whereType<File>()) {
        final name = p.basename(f.path);
        if (!name.endsWith(suffix)) continue;
        try {
          final json = (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
          out[name.substring(0, name.length - suffix.length)] = extract(json);
        } catch (_) {
          // A damaged file is handled (moved aside) when its page loads.
        }
      }
      return out;
    });
  }

  /// Stores image bytes in the document and returns the asset name. The
  /// same bytes always get the same name, so re-inserting an image reuses it.
  Future<String> addAsset(String docId, Uint8List bytes, String extension) async {
    final ext = extension.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final base = '${getCrc32(bytes).toRadixString(16).padLeft(8, '0')}-${bytes.length}';
    for (var n = 0; ; n++) {
      final name = n == 0 ? '$base.$ext' : '$base-$n.$ext';
      final file = assetFile(docId, name);
      if (!await file.exists()) {
        await AtomicFile.writeBytes(file, bytes);
        return name;
      }
      if (_sameBytes(await file.readAsBytes(), bytes)) return name;
    }
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Deletes asset files not named in [used].
  Future<int> deleteAssetsExcept(String docId, Set<String> used) async {
    final d = assetsDir(docId);
    if (!await d.exists()) return 0;
    var removed = 0;
    await for (final f in d.list()) {
      if (f is File && !used.contains(p.basename(f.path))) {
        await f.delete();
        removed++;
      }
    }
    return removed;
  }

  Future<bool> exists(String docId) => manifestFile(docId).exists();

  Future<DocumentManifest> readManifest(String docId) async {
    final file = manifestFile(docId);
    if (!await file.exists()) throw const NotFoundException('The document could not be found on disk.');
    try {
      final json = jsonDecode(await file.readAsString());
      return DocumentManifest.fromJson((json as Map).cast<String, Object?>());
    } on AppException {
      rethrow;
    } catch (e, st) {
      _log.severe('Corrupt manifest for $docId', e, st);
      throw StorageException('This document could not be read.', cause: e);
    }
  }

  Future<void> writeManifest(DocumentManifest manifest) =>
      AtomicFile.writeJson(manifestFile(manifest.id), manifest.toJson());

  /// Reads a page and converts it with [decode] in a background isolate, so
  /// neither JSON parsing nor building the result blocks the UI. [decode]
  /// must be a static or top-level function and its result sendable.
  /// Null when the page has no file yet; a corrupt file is moved aside.
  Future<T?> readPage<T>(String docId, String pageId, T Function(Map<String, Object?> json) decode) =>
      _readJson(pageFile(docId, pageId), decode);

  Future<T?> _readJson<T>(File file, T Function(Map<String, Object?> json) decode) async {
    if (!await file.exists()) return null;
    try {
      final bytes = await file.readAsBytes();
      return await Isolate.run(() => decode((jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>()));
    } catch (e, st) {
      final aside = '${file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}';
      _log.severe('Unreadable ${file.path}, moved to $aside', e, st);
      await file.rename(aside);
      return null;
    }
  }

  /// Builds the page JSON with [encode] from [data] and writes it, all in a
  /// background isolate. [encode] must be a static or top-level function and
  /// [data] sendable.
  Future<void> writePage<D>(String docId, String pageId, D data, Map<String, Object?> Function(D data) encode) async {
    final path = pageFile(docId, pageId).path;
    await Isolate.run(() {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(encode(data))));
      AtomicFile.writeBytesSync(File(path), bytes);
    });
  }

  /// Returns the page JSON, or null when the page has no ink yet.
  /// A corrupt file is moved aside (never overwritten silently) and treated as empty.
  Future<Map<String, Object?>?> readPageJson(String docId, String pageId) async {
    final file = pageFile(docId, pageId);
    if (!await file.exists()) return null;
    try {
      final bytes = await file.readAsBytes();
      return await Isolate.run(() => (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>());
    } catch (e, st) {
      final aside = '${file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}';
      _log.severe('Corrupt page $pageId in $docId, moved to $aside', e, st);
      await file.rename(aside);
      return null;
    }
  }

  /// Encodes and writes the page off the UI isolate.
  Future<void> writePageJson(String docId, String pageId, Map<String, Object?> json) async {
    final path = pageFile(docId, pageId).path;
    await Isolate.run(() {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(json)));
      AtomicFile.writeBytesSync(File(path), bytes);
    });
  }

  /// Deletes a page's ink and items files.
  Future<void> deletePageFile(String docId, String pageId) async {
    for (final file in [pageFile(docId, pageId), itemsFile(docId, pageId), ocrFile(docId, pageId)]) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> copyPageFile(String docId, String fromPageId, String toPageId) async {
    final from = pageFile(docId, fromPageId);
    if (await from.exists()) {
      await AtomicFile.writeBytes(pageFile(docId, toPageId), await from.readAsBytes());
    }
  }

  Future<String> readNote(String docId) async {
    final file = noteFile(docId);
    return await file.exists() ? file.readAsString() : '';
  }

  Future<void> writeNote(String docId, String markdown) => AtomicFile.writeString(noteFile(docId), markdown);

  Future<void> writeThumbnail(String docId, Uint8List png) => AtomicFile.writeBytes(thumbnailFile(docId), png);

  /// Copies an imported PDF into the document directory. The copy is the
  /// immutable source; annotations are stored separately.
  Future<void> importSourcePdf(String docId, File source) async {
    final target = sourcePdf(docId);
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await source.copy(tmp.path);
    await tmp.rename(target.path);
  }

  /// Deletes the document and its saved versions.
  Future<void> deleteDocument(String docId) async {
    final d = dir(docId);
    if (await d.exists()) await d.delete(recursive: true);
    final versions = Directory(p.join(paths.versionsDir.path, docId));
    if (await versions.exists()) await versions.delete(recursive: true);
  }
}
