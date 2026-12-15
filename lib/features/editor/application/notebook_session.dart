import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, PdfOutlineNode, PdfPasswordException;
import 'package:flutter/painting.dart';
import 'package:logging/logging.dart';

import '../../../core/filesystem/version_store.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/document_store.dart';
import '../../../core/models/document_manifest.dart';
import '../../../core/models/page_spec.dart';
import '../../../core/models/save_status.dart';
import '../../../core/services/save_coordinator.dart';
import '../../../core/utils/debouncer.dart';
import '../../../core/utils/ids.dart';
import '../../drawing/controller/drawing_controller.dart';
import '../../drawing/history/ink_edit.dart';
import '../../drawing/model/page_ink.dart';
import '../../drawing/model/page_item.dart';
import '../../search/handwriting_index.dart';
import '../../drawing/model/stroke.dart';
import '../../drawing/tools/tool_settings.dart';
import '../../library/data/library_repository.dart';
import '../../pdf_viewer/pdf_import_service.dart';
import '../../pdf_viewer/pdf_page_renderer.dart';
import '../../../core/services/clipboard_service.dart' show imageFileExtensions;
import 'image_import.dart';
import 'ink_clip.dart';
import 'page_transfer.dart';
import 'thumbnail_renderer.dart';

final _log = Logger('NotebookSession');

/// One open notebook or PDF document: its pages, lazily loaded ink, page
/// operations and autosave. Pure application logic; no widgets.
class NotebookSession extends ChangeNotifier implements InkStore {
  NotebookSession({
    required this.documentId,
    required this._store,
    required this._library,
    required this._saves,
    required ToolSettings tools,
    this.renderThumbnails = true,
    this._handwriting,
    VersionStore? versions,
    Duration autosaveDelay = const Duration(milliseconds: 1200),
    Duration autosaveMaxDelay = const Duration(seconds: 6),
  }) : _versions = versions == null ? null : VersionTimer(versions, documentId),
       _versionStore = versions {
    drawing = DrawingController(store: this, settings: tools);
    _autosave = Debouncer(delay: autosaveDelay, maxDelay: autosaveMaxDelay, action: flush);
    _saves.register(this, flush);
  }

  final String documentId;
  final VersionTimer? _versions;
  final VersionStore? _versionStore;

  /// Copies pages to and from other documents.
  late final PageTransfer _transfer = PageTransfer(
    _store,
    _library,
    versions: _versionStore,
    handwriting: _handwriting,
  );

  /// PDF renderers replaced after pages were added to the PDF, kept until
  /// close because page layers may still be drawing with them.
  final _retiredPdf = <PdfPageRenderer>[];

  /// Keeps search text current (text boxes and recognised handwriting).
  final HandwritingIndexer? _handwriting;
  final DocumentStore _store;
  final LibraryRepository _library;
  final SaveCoordinator _saves;
  final bool renderThumbnails;

  late final DrawingController drawing;
  late final Debouncer _autosave;

  DocumentManifest? _manifest;
  PdfPageRenderer? pdf;
  Object? loadError;
  bool _disposed = false;

  final _inks = <String, PageInk>{};
  final _loading = <String, Future<void>>{};
  final _dirtyPages = <String>{};

  /// Versions last written to disk, per page; missing means never written.
  final _savedStrokes = <String, int>{};
  final _savedItems = <String, int>{};

  /// Text boxes changed since the search text was last rebuilt.
  bool _textDirty = false;

  /// Set when images were removed, so unused files are cleaned up on close.
  bool _assetsMayBeUnused = false;
  final _deletedPages = <String>{};
  bool _manifestDirty = false;
  bool _thumbnailDirty = false;
  Future<void>? _flushing;

  final ValueNotifier<SaveStatus> saveStatus = ValueNotifier(SaveStatus.saved);

  bool get isOpen => _manifest != null;
  DocumentManifest get manifest => _manifest!;
  List<PageSpec> get pages => manifest.pages;
  String get title => manifest.title;

  bool get hasUnsavedChanges => _dirtyPages.isNotEmpty || _deletedPages.isNotEmpty || _manifestDirty || _textDirty;

  // ------------------------------------------------------------------ open

  Future<void> open() async {
    try {
      final manifest = await _store.readManifest(documentId);
      if (manifest.pages.isEmpty) throw const StorageException('This document has no pages.');
      _manifest = manifest;
      _base = manifest;
      await _remember(_store.manifestFile(documentId));
      if (manifest.pages.any((p) => p.isPdf)) {
        final source = _store.sourcePdf(documentId);
        if (await source.exists()) {
          pdf = await PdfPageRenderer.open(source);
          drawing.highlightSnapper = _snapHighlight;
        } else {
          _log.warning('Source PDF missing for $documentId');
        }
      }
      unawaited(_library.markOpened(documentId));
    } catch (e, st) {
      _log.severe('Failed to open $documentId', e, st);
      loadError = e;
    }
    if (!_disposed) notifyListeners();
  }

  Future<List<HighlightBand>?> _snapHighlight(String pageId, List<Offset> points) async {
    final spec = pageById(pageId);
    final index = spec?.background.pdfPageIndex;
    if (spec == null || !spec.isPdf || index == null || pdf == null) return null;
    return pdf!.snapHighlight(index, points);
  }

  PageSpec? pageById(String id) {
    for (final p in pages) {
      if (p.id == id) return p;
    }
    return null;
  }

  int indexOfPage(String id) => pages.indexWhere((p) => p.id == id);

  // ------------------------------------------------------------------- ink

  /// Loaded ink for drawing; null until [ensureInk] completes.
  @override
  PageInk? inkFor(String pageId) => _inks[pageId];

  /// Returns the page ink, loading it from disk on first use.
  PageInk? ensureInk(String pageId) {
    final ink = _inks[pageId];
    if (ink != null) return ink;
    unawaited(_loading[pageId] ??= _loadInk(pageId));
    return null;
  }

  Future<void> loadInk(String pageId) {
    if (_inks.containsKey(pageId)) return Future.value();
    return _loading[pageId] ??= _loadInk(pageId);
  }

  Future<void> _loadInk(String pageId) async {
    List<Stroke> strokes;
    List<PageItem> items;
    try {
      strokes = await _store.readPage(documentId, pageId, InkCodec.decode) ?? [];
    } catch (e, st) {
      _log.severe('Could not load ink for page $pageId', e, st);
      strokes = [];
    }
    try {
      items = await _store.readItems(documentId, pageId, ItemCodec.decode) ?? [];
    } catch (e, st) {
      _log.severe('Could not load items for page $pageId', e, st);
      items = [];
    }
    if (_disposed) return;
    final ink = PageInk(pageId, strokes, items);
    await _remember(_store.pageFile(documentId, pageId));
    await _remember(_store.itemsFile(documentId, pageId));
    if (_disposed) return;
    _inks[pageId] = ink;
    _savedStrokes[pageId] = ink.strokesVersion;
    _savedItems[pageId] = ink.itemsVersion;
    _loading.remove(pageId)?.ignore();
    notifyListeners();
  }

  @override
  void inkChanged(String pageId) {
    final ink = _inks[pageId];
    if (ink != null && ink.itemsVersion != _savedItems[pageId]) {
      _textDirty = true;
      _assetsMayBeUnused = true;
    }
    _dirtyPages.add(pageId);
    if (pages.isNotEmpty && pages.first.id == pageId) _thumbnailDirty = true;
    _markPending();
  }

  void _markPending() {
    saveStatus.value = SaveStatus.pending;
    _autosave.schedule();
  }

  // ---------------------------------------------------------- page actions

  void _setPages(List<PageSpec> pages) {
    _manifest = manifest.copyWith(pages: List.unmodifiable(pages));
    _manifestDirty = true;
    _thumbnailDirty = true;
    _markPending();
    notifyListeners();
  }

  /// Inserts a page after [index] (or at the end). Size defaults to the
  /// neighbouring page; PDF neighbours produce a ruled page of the same size.
  String insertPage({int? afterIndex, PageBackground? background, Size? size}) {
    final list = [...pages];
    final at = (afterIndex ?? list.length - 1).clamp(-1, list.length - 1) + 1;
    final neighbour = list[(at - 1).clamp(0, list.length - 1)];
    final bg = background ?? (neighbour.isPdf ? const PageBackground(style: PaperStyle.ruled) : neighbour.background);
    final spec = PageSpec(
      id: newId(),
      width: size?.width ?? neighbour.width,
      height: size?.height ?? neighbour.height,
      background: bg,
    );
    list.insert(at, spec);
    _inks[spec.id] = PageInk(spec.id);
    _setPages(list);
    return spec.id;
  }

  // ---------------------------------------------------------------- audio

  List<AudioRecording> get recordings => manifest.recordings;

  AudioRecording? recordingById(String id) => recordings.where((r) => r.id == id).firstOrNull;

  File audioFile(AudioRecording r) => _store.audioFile(documentId, r.fileName);

  /// Where a new recording [id] is written.
  File newAudioFile(String id) => _store.audioFile(documentId, '$id.m4a');

  /// Keeps a finished recording with the document.
  void addRecording(AudioRecording recording) => _setRecordings([...recordings, recording]);

  void renameRecording(String id, String title) {
    final t = title.trim();
    if (t.isEmpty) return;
    _setRecordings([for (final r in recordings) r.id == id ? r.copyWith(title: t) : r]);
  }

  /// Removes a recording and its file. Ink keeps its (now unused) links.
  Future<void> deleteRecording(String id) async {
    final r = recordingById(id);
    if (r == null) return;
    _setRecordings([
      for (final x in recordings)
        if (x.id != id) x,
    ]);
    await flush();
    final file = audioFile(r);
    if (await file.exists()) await file.delete();
  }

  void _setRecordings(List<AudioRecording> list) {
    _manifest = manifest.copyWith(recordings: List.unmodifiable(list));
    _manifestDirty = true;
    _markPending();
    notifyListeners();
  }

  // ------------------------------------------------ pages across documents

  /// Copies [pageIndexes] of [fromDocId] into this document after
  /// [afterIndex] (or at the end), keeping a version from before. Returns
  /// the index of the first inserted page.
  Future<int> insertPagesFrom(String fromDocId, List<int> pageIndexes, {int? afterIndex}) async {
    final source = await _store.readManifest(fromDocId);
    final chosen = [
      for (final i in pageIndexes)
        if (i >= 0 && i < source.pages.length) source.pages[i],
    ];
    if (chosen.isEmpty) throw const InvalidOperationException('That document has no such pages.');
    await saveVersion('Before inserting pages');
    final specs = await _transfer.copyFiles(fromDocId, chosen, documentId);
    return _adopt(specs, afterIndex);
  }

  /// Adds every page of the PDF [file] after [afterIndex] (or at the end).
  /// The pages keep their text and links, as on import.
  Future<int> insertPdf(File file, {int? afterIndex}) async {
    await PdfImportService.validateFile(file);
    final List<Size> sizes;
    try {
      final doc = await PdfDocument.openFile(file.path);
      try {
        sizes = [for (final p in doc.pages) Size(p.width, p.height)];
      } finally {
        await doc.dispose();
      }
    } on PdfPasswordException {
      throw const ImportValidationException('That PDF is password-protected. Remove the password and try again.');
    }
    if (sizes.isEmpty) throw const ImportValidationException('That PDF has no pages.');
    await saveVersion('Before inserting a PDF');
    final first = await _transfer.appendPdfPages(documentId, [
      for (var i = 0; i < sizes.length; i++) (path: file.path, index: i),
    ]);
    final specs = [
      for (var i = 0; i < sizes.length; i++)
        PageSpec(
          id: newId(),
          width: sizes[i].width,
          height: sizes[i].height,
          background: PageBackground.pdf(first + i),
        ),
    ];
    return _adopt(specs, afterIndex);
  }

  /// Longest side, in points, of a page made from a picture.
  static const imagePageSide = 842.0;

  /// Adds one page per picture after [afterIndex] (or at the end), each
  /// the shape of its picture with the picture filling it. Returns the
  /// index of the first new page.
  Future<int> insertImagePages(List<Uint8List> images, {int? afterIndex}) async {
    if (images.isEmpty) throw const InvalidOperationException('Choose at least one picture.');
    final prepared = <(String, int, int)>[];
    for (final bytes in images) {
      prepared.add(await _storeImage(bytes));
    }
    final specs = <PageSpec>[];
    for (final (asset, w, h) in prepared) {
      final size = imagePageSize(w, h);
      final spec = PageSpec(
        id: newId(),
        width: size.width,
        height: size.height,
        background: const PageBackground(style: PaperStyle.blank),
      );
      final item = ImageItem(id: newId(), asset: asset, rect: Offset.zero & size);
      await _store.writeItems(documentId, spec.id, <PageItem>[item], ItemCodec.encode, isEmpty: false);
      specs.add(spec);
    }
    return _adopt(specs, afterIndex);
  }

  /// A page the shape of a [w]×[h] picture, its longer side
  /// [imagePageSide], neither side under a seventh of it.
  static Size imagePageSize(int w, int h) {
    final ratio = (h / math.max(1, w)).clamp(1 / 7, 7.0);
    return ratio >= 1
        ? Size((imagePageSide / ratio).roundToDouble(), imagePageSide)
        : Size(imagePageSide, (imagePageSide * ratio).roundToDouble());
  }

  /// Puts pages whose files are already in this document into its page
  /// list, reopening the PDF if pages were added to it.
  Future<int> _adopt(List<PageSpec> specs, int? afterIndex) async {
    if (specs.any((s) => s.isPdf)) {
      final old = pdf;
      pdf = await PdfPageRenderer.open(_store.sourcePdf(documentId));
      drawing.highlightSnapper = _snapHighlight;
      if (old != null) _retiredPdf.add(old);
    }
    final at = (afterIndex ?? pages.length - 1).clamp(-1, pages.length - 1) + 1;
    _textDirty = true;
    _setPages([...pages]..insertAll(at, specs));
    // Saved now: the new pages' files are already on disk.
    await flush();
    return at;
  }

  /// Copies (or, with [move], moves) pages of this document to the end of
  /// [toDocId], which must not be open.
  Future<void> sendPages(List<int> pageIndexes, String toDocId, {required bool move}) async {
    final indexes = _validIndexes(pageIndexes, removing: move);
    await flush();
    await _transfer.appendToDocument(documentId, [for (final i in indexes) pages[i]], toDocId);
    if (move) _deletePages(indexes);
  }

  /// A new notebook holding copies of these pages (moved, with [move]).
  /// Returns its id.
  Future<String> extractPages(List<int> pageIndexes, {required String title, required bool move}) async {
    final indexes = _validIndexes(pageIndexes, removing: move);
    await flush();
    final folderId = (await _library.getDocument(documentId))?.folderId;
    final id = await _transfer.extractToNewNotebook(
      documentId,
      [for (final i in indexes) pages[i]],
      title: title,
      folderId: folderId,
    );
    if (move) _deletePages(indexes);
    return id;
  }

  List<int> _validIndexes(List<int> pageIndexes, {required bool removing}) {
    final indexes = {
      for (final i in pageIndexes)
        if (i >= 0 && i < pages.length) i,
    }.toList()..sort();
    if (indexes.isEmpty) throw const InvalidOperationException('Choose at least one page.');
    if (removing && indexes.length >= pages.length) {
      throw const InvalidOperationException('A document needs at least one page. Copy the pages instead.');
    }
    return indexes;
  }

  void _deletePages(List<int> sortedIndexes) {
    for (final i in sortedIndexes.reversed) {
      deletePage(i);
    }
  }

  Future<String> duplicatePage(int index) async {
    final source = pages[index];
    await loadInk(source.id);
    final copy = source.copyWith(id: newId()).withBookmark(null);
    final from = _inks[source.id]!;
    final strokes = [for (final s in from.strokes) s.copyWith(id: newId())];
    final items = [for (final i in from.items) i.copyWithId(newId())];
    _inks[copy.id] = PageInk(copy.id, strokes, items);
    if (items.isNotEmpty) _textDirty = true;
    _dirtyPages.add(copy.id);
    _setPages([...pages]..insert(index + 1, copy));
    return copy.id;
  }

  /// Removes a page. The last remaining page cannot be deleted.
  void deletePage(int index) {
    if (pages.length <= 1) throw const InvalidOperationException('A document needs at least one page.');
    final spec = pages[index];
    drawing.history.forgetPage(spec.id);
    if (drawing.selection?.pageId == spec.id) drawing.clearSelection();
    final removed = _inks.remove(spec.id);
    if (removed != null && removed.items.isNotEmpty) {
      _textDirty = true;
      _assetsMayBeUnused |= removed.items.any((i) => i is ImageItem);
    }
    removed?.dispose();
    _dirtyPages.remove(spec.id);
    _savedStrokes.remove(spec.id);
    _savedItems.remove(spec.id);
    _deletedPages.add(spec.id);
    _setPages([...pages]..removeAt(index));
  }

  void movePage(int from, int to) {
    if (from == to || from < 0 || from >= pages.length) return;
    final list = [...pages];
    final spec = list.removeAt(from);
    list.insert(to.clamp(0, list.length), spec);
    _setPages(list);
  }

  /// Changes the paper of one page, or of all paper pages when [index] is null.
  void setPaper(PaperStyle style, {int? index, double? spacing}) {
    final list = [
      for (var i = 0; i < pages.length; i++)
        if ((index == null || i == index) && !pages[i].isPdf)
          pages[i].copyWith(
            background: pages[i].background.copyWith(style: style, spacing: spacing),
          )
        else
          pages[i],
    ];
    _setPages(list);
  }

  /// Bookmarks the page at [index] as [name], or removes its bookmark.
  void setBookmark(int index, String? name) {
    final clean = name?.trim();
    final list = [...pages];
    list[index] = list[index].withBookmark(clean == null ? null : (clean.isEmpty ? 'Page ${index + 1}' : clean));
    _setPages(list);
  }

  /// Bookmarked pages in page order.
  List<({int index, PageSpec page})> get bookmarks => [
    for (var i = 0; i < pages.length; i++)
      if (pages[i].bookmark != null) (index: i, page: pages[i]),
  ];

  /// The source PDF's table of contents, pointing at this notebook's pages.
  /// Entries whose PDF page was deleted have no page.
  Future<List<OutlineEntry>> outline() async {
    final nodes = await pdf?.outline() ?? const [];
    final pageOf = <int, String>{};
    for (final p in pages) {
      final i = p.background.pdfPageIndex;
      if (p.isPdf && i != null) pageOf.putIfAbsent(i, () => p.id);
    }
    List<OutlineEntry> convert(List<PdfOutlineNode> nodes) => [
      for (final n in nodes)
        OutlineEntry(
          title: n.title.trim().isEmpty ? 'Untitled' : n.title.trim(),
          pageId: n.dest == null ? null : pageOf[n.dest!.pageNumber - 1],
          children: convert(n.children),
        ),
    ];
    return convert(nodes);
  }

  Future<void> rename(String title) async {
    final clean = title.trim();
    if (clean.isEmpty || clean == manifest.title) return;
    _manifest = manifest.copyWith(title: clean);
    _manifestDirty = true;
    notifyListeners();
    await flush();
    await _library.renameDocument(documentId, clean);
  }

  // ------------------------------------------------------------------ save

  /// Writes all pending changes. Calls are serialised; a call made while a
  /// flush is running waits for it and then flushes anything newer.
  Future<void> flush() async {
    while (_flushing != null) {
      await _flushing;
    }
    if (!isOpen || !hasUnsavedChanges) {
      if (saveStatus.value == SaveStatus.pending) saveStatus.value = SaveStatus.saved;
      return;
    }
    final run = _saveWithVersions();
    _flushing = run;
    _saves.track(run);
    try {
      await run;
    } finally {
      _flushing = null;
    }
  }

  Future<void> _saveWithVersions() async {
    await _versions?.beforeSave();
    await _doFlush();
    await _versions?.afterSave();
  }

  Future<void> _doFlush() async {
    _autosave.cancel();
    final merged = await _mergeChangesFromElsewhere();
    final pagesToWrite = {..._dirtyPages};
    final pagesToDelete = {..._deletedPages};
    final writeManifest = _manifestDirty || pagesToWrite.isNotEmpty || merged;
    final thumbnail = _thumbnailDirty;
    final reindex = _textDirty;
    var inkWritten = false;
    _textDirty = false;
    _dirtyPages.clear();
    _deletedPages.clear();
    _manifestDirty = false;
    _thumbnailDirty = false;
    saveStatus.value = SaveStatus.saving;
    try {
      for (final pageId in pagesToWrite) {
        final ink = _inks[pageId];
        if (ink == null) continue;
        // Write only what changed: a text edit does not rewrite heavy ink.
        final strokesVersion = ink.strokesVersion, itemsVersion = ink.itemsVersion;
        if (_savedStrokes[pageId] != strokesVersion) {
          await _store.writePage(documentId, pageId, InkCodec.toData(ink.strokes), InkCodec.encodeData);
          await _remember(_store.pageFile(documentId, pageId));
          _savedStrokes[pageId] = strokesVersion;
          inkWritten = true;
        }
        if (_savedItems[pageId] != itemsVersion) {
          final items = ink.items;
          await _store.writeItems(
            documentId,
            pageId,
            [for (final i in items) i.toJson()],
            _encodeItemJson,
            isEmpty: items.isEmpty,
          );
          await _remember(_store.itemsFile(documentId, pageId));
          _savedItems[pageId] = itemsVersion;
        }
      }
      for (final pageId in pagesToDelete) {
        await _store.deletePageFile(documentId, pageId);
      }
      if (writeManifest) {
        _manifest = manifest.copyWith(updatedAt: DateTime.now());
        await _store.writeManifest(manifest);
        _base = manifest;
        await _remember(_store.manifestFile(documentId));
      }
      // A deleted page takes its text and handwriting out of search.
      final textChanged = reindex || pagesToDelete.isNotEmpty;
      if (_handwriting case final index?) {
        await index.documentSaved(documentId, textChanged: textChanged, inkChanged: inkWritten);
      } else if (textChanged) {
        await DocumentText.refresh(_store, _library, documentId, handwriting: true);
      }
      if (thumbnail && renderThumbnails) await _writeThumbnail();
      await _library.recordSave(documentId, pageCount: pages.length);
      saveStatus.value = hasUnsavedChanges ? SaveStatus.pending : SaveStatus.saved;
    } catch (e, st) {
      _log.severe('Save failed for $documentId', e, st);
      // Keep the changes pending so the next flush retries them.
      _dirtyPages.addAll(pagesToWrite);
      _deletedPages.addAll(pagesToDelete);
      _manifestDirty |= writeManifest;
      _thumbnailDirty |= thumbnail;
      _textDirty |= reindex;
      saveStatus.value = SaveStatus.failed;
      if (!_disposed) _autosave.schedule();
    }
  }

  // ------------------------------------------- changes from other devices

  /// What each file read or written here looked like then, by path. A file
  /// that no longer matches was changed by something else: in a synced
  /// library, another device.
  final _seen = <String, String>{};

  /// The manifest as last read or written, to tell their changes from ours.
  DocumentManifest? _base;

  /// Counts saves that had to bring in changes made elsewhere meanwhile;
  /// the editor tells the user.
  final ValueNotifier<int> mergedFromElsewhere = ValueNotifier(0);

  static Future<String> _stampOf(File f) async {
    try {
      final s = await f.stat();
      if (s.type == FileSystemEntityType.notFound) return '';
      return '${s.modified.microsecondsSinceEpoch}:${s.size}';
    } on FileSystemException {
      return '';
    }
  }

  Future<void> _remember(File f) async => _seen[f.path] = await _stampOf(f);

  /// Whether a file of this document changed since it was read or saved here.
  Future<bool> changedElsewhere() async {
    for (final MapEntry(key: path, value: stamp) in _seen.entries) {
      if (await _stampOf(File(path)) != stamp) return true;
    }
    return false;
  }

  /// Before saving over changes made elsewhere: keeps the document as it is
  /// on disk as a version, and takes in their new pages, title and
  /// recordings. Where both changed the same page, ours is saved and theirs
  /// stays in Version History. Returns whether anything was merged.
  Future<bool> _mergeChangesFromElsewhere() async {
    if (!isOpen || !await changedElsewhere()) return false;
    _log.info('$documentId changed elsewhere while open; merging');
    try {
      await _versions?.named('Changes from another device');
    } catch (e, st) {
      _log.warning('Could not keep the other version of $documentId', e, st);
    }
    DocumentManifest? theirs;
    try {
      theirs = await _store.readManifest(documentId);
    } catch (e) {
      theirs = null; // removed or half-synced: ours is written whole
    }
    if (theirs != null) {
      final before = pages.length;
      _manifest = mergeManifests(base: _base, ours: manifest, theirs: theirs);
      if (pages.length != before) _thumbnailDirty = true;
    }
    // Pages they changed: ours is kept where it was also edited here (theirs
    // is in the version just taken); the rest show their version.
    final stale = <String>[];
    for (final id in [..._inks.keys]) {
      if (_dirtyPages.contains(id) || !await _pageChanged(id)) continue;
      stale.add(id);
    }
    _forgetPages(stale);
    mergedFromElsewhere.value++;
    if (!_disposed) notifyListeners();
    return true;
  }

  Future<bool> _pageChanged(String pageId) async {
    for (final f in [_store.pageFile(documentId, pageId), _store.itemsFile(documentId, pageId)]) {
      if (await _stampOf(f) != (_seen[f.path] ?? '')) return true;
    }
    return false;
  }

  /// Drops loaded pages so they are read again from disk when shown.
  void _forgetPages(List<String> ids) {
    if (ids.isEmpty) return;
    drawing.clearSelection();
    for (final id in ids) {
      _inks.remove(id);
      _savedStrokes.remove(id);
      _savedItems.remove(id);
      drawing.history.forgetPage(id);
      _seen.remove(_store.pageFile(documentId, id).path);
      _seen.remove(_store.itemsFile(documentId, id).path);
    }
  }

  /// Our version of a document combined with one saved elsewhere since
  /// [base]: their added pages go in after the page they followed; pages
  /// either side deleted stay (nothing is lost); their title is taken if
  /// ours was not changed; recordings from both are kept.
  static DocumentManifest mergeManifests({
    required DocumentManifest? base,
    required DocumentManifest ours,
    required DocumentManifest theirs,
  }) {
    final known = {for (final p in ours.pages) p.id, for (final p in base?.pages ?? const <PageSpec>[]) p.id};
    final pages = [...ours.pages];
    for (final (i, page) in theirs.pages.indexed) {
      if (known.contains(page.id)) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = pages.indexWhere((p) => p.id == theirs.pages[j].id);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      pages.insert(at, page);
      known.add(page.id);
    }
    final recordingIds = {for (final r in ours.recordings) r.id, for (final r in base?.recordings ?? []) r.id};
    return ours.copyWith(
      title: base != null && ours.title == base.title ? theirs.title : ours.title,
      pages: List.unmodifiable(pages),
      recordings: [...ours.recordings, ...theirs.recordings.where((r) => !recordingIds.contains(r.id))],
    );
  }

  /// With nothing unsaved here: shows the document as it now is on disk,
  /// after another device changed it. Returns whether anything changed.
  Future<bool> reloadFromDisk() async {
    if (!isOpen || hasUnsavedChanges || _flushing != null || !await changedElsewhere()) return false;
    final DocumentManifest fresh;
    try {
      fresh = await _store.readManifest(documentId);
    } catch (e) {
      return false; // mid-sync; the next change event tries again
    }
    if (hasUnsavedChanges || fresh.pages.isEmpty) return false;
    final stale = <String>[];
    for (final id in [..._inks.keys]) {
      if (!fresh.pages.any((p) => p.id == id) || await _pageChanged(id)) stale.add(id);
    }
    if (hasUnsavedChanges) return false;
    _manifest = fresh;
    _base = fresh;
    await _remember(_store.manifestFile(documentId));
    _forgetPages(stale);
    if (!_disposed) notifyListeners();
    return true;
  }

  static Map<String, Object?> _encodeItemJson(List<Map<String, Object?>> items) => {
    'schema': ItemCodec.currentSchema,
    'items': items,
  };

  // ---------------------------------------------------------------- images

  /// Image types that can be placed on a page.
  static const imageExtensions = imageFileExtensions;

  /// Longest side, in pixels, kept for placed images. Larger pictures are
  /// scaled down once on import so pages stay light.
  static const maxImagePixels = 4096;

  /// Adds the image in [file] to the page at [pageIndex], centred and fitted
  /// to the page, and selects it. Returns the new item.
  Future<ImageItem> insertImage(File file, {required int pageIndex, Offset? at}) async =>
      (await insertImages([await file.readAsBytes()], pageIndex: pageIndex, at: at)).single;

  /// Places images (encoded bytes of any supported format) on the page at
  /// [pageIndex], centred on [at] in page points (the page centre when null),
  /// fitted to the page and kept inside it; several images cascade. All of
  /// them become one undo step and the new selection. The format is read from
  /// the bytes, so pasted data and misnamed files work.
  Future<List<ImageItem>> insertImages(List<Uint8List> images, {required int pageIndex, Offset? at}) async {
    if (images.isEmpty) return const [];
    final prepared = <(String, int, int)>[];
    for (final bytes in images) {
      prepared.add(await _storeImage(bytes));
    }
    final spec = pages[pageIndex.clamp(0, pages.length - 1)];
    await loadInk(spec.id);
    final page = Size(spec.width, spec.height);
    final centre = at ?? page.center(Offset.zero);
    final items = <ImageItem>[
      for (final (i, (asset, w, h)) in prepared.indexed)
        ImageItem(
          id: newId(),
          asset: asset,
          rect: _placeInside(page, _fittedSize(page, w, h), centre + Offset(24.0 * i, 24.0 * i)),
        ),
    ];
    drawing.commit(
      InkEdit(pageId: spec.id, addedItems: items, label: items.length == 1 ? 'Insert Image' : 'Insert Images'),
    );
    drawing.selectItems(spec.id, items.map((i) => i.id));
    return items;
  }

  /// Adds a text box holding [text] with its top-left corner at [at] (the
  /// page centre when null), and selects it.
  Future<TextItem> insertText(String text, {required int pageIndex, Offset? at}) async {
    final spec = pages[pageIndex.clamp(0, pages.length - 1)];
    await loadInk(spec.id);
    final page = Size(spec.width, spec.height);
    final width = math.min(320.0, page.width - 48);
    var item = TextItem(
      id: newId(),
      origin: Offset.zero,
      width: width,
      text: text.trimRight(),
      fontSize: drawing.settings.textFontSize,
      color: drawing.settings.textColor,
    );
    final topLeft = at ?? page.center(Offset.zero) - Offset(width / 2, item.height / 2);
    item = item.copyWith(
      origin: _placeInside(page, item.bounds.size, topLeft + item.bounds.size.center(Offset.zero)).topLeft,
    );
    drawing.commit(InkEdit(pageId: spec.id, addedItems: [item], label: 'Paste Text'));
    drawing.selectItems(spec.id, [item.id]);
    return item;
  }

  // ------------------------------------------------------------ clipboard

  /// The selection as a clip, with the bytes of its images, plus a PNG of it
  /// for other apps. Null without a selection.
  Future<(InkClip, Uint8List?)?> copySelection() async {
    final content = drawing.selectedContent();
    if (content == null) return null;
    final assets = <String, Uint8List>{};
    for (final item in content.items.whereType<ImageItem>()) {
      final file = assetFile(item.asset);
      if (!assets.containsKey(item.asset) && await file.exists()) assets[item.asset] = await file.readAsBytes();
    }
    final clip = InkClip(
      documentId: documentId,
      pageId: content.pageId,
      strokes: content.strokes,
      items: content.items,
      bounds: content.bounds,
      assets: assets,
    );
    Uint8List? png;
    try {
      png = await SelectionImage.render(content.strokes, content.items, content.bounds, assetFile);
    } catch (e, st) {
      _log.warning('Could not draw the selection for the clipboard', e, st);
    }
    return (clip, png);
  }

  /// Pastes [clip] on the page at [pageIndex]: centred on [at] when given;
  /// else in the same place, nudged when that would cover the original.
  /// Image files are (re-)added to this notebook as needed.
  Future<void> pasteClip(InkClip clip, {required int pageIndex, Offset? at}) async {
    if (clip.isEmpty) return;
    final spec = pages[pageIndex.clamp(0, pages.length - 1)];
    await loadInk(spec.id);
    var items = clip.items;
    // Always re-add the images: they may come from another notebook, or have
    // been cleaned up here after a cut. Same bytes keep the same file.
    {
      final renamed = <String, String>{};
      for (final MapEntry(key: name, value: bytes) in clip.assets.entries) {
        renamed[name] = await _store.addAsset(documentId, bytes, name.split('.').last);
      }
      items = [
        for (final i in items)
          if (i is ImageItem)
            if (renamed[i.asset] case final asset?) ImageItem(id: i.id, asset: asset, rect: i.rect) else i
          else
            i,
      ];
    }
    final page = Size(spec.width, spec.height);
    final sameSpot = clip.documentId == documentId && clip.pageId == spec.id;
    final target = at != null
        ? _placeInside(page, clip.bounds.size, at)
        : _placeInside(page, clip.bounds.size, clip.bounds.center + (sameSpot ? const Offset(16, 16) : Offset.zero));
    drawing.placeCopies(spec.id, clip.strokes, items, target.topLeft - clip.bounds.topLeft);
  }

  /// 1 image pixel = 0.75 pt (96 dpi), fitted into 60 % of the page.
  static Size _fittedSize(Size page, int w, int h) {
    final size = Size(w * 0.75, h * 0.75);
    final fit = math.min(1.0, math.min(page.width * 0.6 / size.width, page.height * 0.6 / size.height));
    return size * fit;
  }

  /// A [size] rect centred on [centre], moved as little as needed to lie
  /// inside the page.
  static Rect _placeInside(Size page, Size size, Offset centre) {
    var r = Rect.fromCenter(center: centre, width: size.width, height: size.height);
    final dx = r.left < 0 ? -r.left : (r.right > page.width ? page.width - r.right : 0.0);
    final dy = r.top < 0 ? -r.top : (r.bottom > page.height ? page.height - r.bottom : 0.0);
    r = r.shift(Offset(dx, dy));
    return r;
  }

  /// Stores [bytes] as a document asset, converting what PDF export cannot
  /// embed (and scaling down very large pictures). Returns the asset name and
  /// the stored pixel size.
  Future<(String, int, int)> _storeImage(Uint8List bytes) async {
    final type = sniffImageType(bytes);
    if (type == null) {
      throw const InvalidOperationException(
        'This is not an image Papyr can place. Use PNG, JPEG, GIF, WebP, BMP or TIFF.',
      );
    }
    var data = bytes;
    var ext = type;
    // Formats PDF export cannot embed (and that the engine may not even
    // read, like TIFF) are converted before anything else.
    var convert = !_embeddable.contains(type);
    if (!convert) {
      final (int w, int h) = await _imageSize(data);
      convert = math.max(w, h) > maxImagePixels;
    }
    if (convert) (data, ext) = await shrinkImage(data, maxImagePixels);
    final (int pw, int ph) = await _imageSize(data);
    return (await _store.addAsset(documentId, data, ext), pw, ph);
  }

  /// Stored as they are; anything else is re-encoded on import.
  static const _embeddable = {'png', 'jpg', 'gif'};

  /// The image format of [b], judged by its first bytes, or null.
  static String? sniffImageType(Uint8List b) {
    bool starts(List<int> sig, [int at = 0]) {
      if (b.length < at + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (b[at + i] != sig[i]) return false;
      }
      return true;
    }

    if (starts([0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (starts([0xFF, 0xD8, 0xFF])) return 'jpg';
    if (starts('GIF8'.codeUnits)) return 'gif';
    if (starts('RIFF'.codeUnits) && starts('WEBP'.codeUnits, 8)) return 'webp';
    if (starts('BM'.codeUnits)) return 'bmp';
    if (starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A])) return 'tiff';
    return null;
  }

  static Future<(int, int)> _imageSize(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = (descriptor.width, descriptor.height);
      descriptor.dispose();
      return size;
    } catch (_) {
      throw const InvalidOperationException('This file is not an image Papyr can read.');
    } finally {
      buffer.dispose();
    }
  }

  File assetFile(String name) => _store.assetFile(documentId, name);

  /// Removes image files no page refers to any more (deleted images, deleted
  /// pages). Undo history ends with the session, so nothing can bring them back.
  Future<void> _deleteUnusedAssets() async {
    try {
      final perPage = await _store.readAllItems(documentId, ItemCodec.assetsOf);
      final live = {for (final p in pages) p.id};
      final used = {
        for (final MapEntry(key: id, value: assets) in perPage.entries)
          if (live.contains(id)) ...assets,
      };
      final removed = await _store.deleteAssetsExcept(documentId, used);
      if (removed > 0) _log.info('Removed $removed unused image(s) from $documentId');
    } catch (e, st) {
      _log.warning('Image clean-up failed for $documentId', e, st);
    }
  }

  Future<void> _writeThumbnail() async {
    try {
      final first = pages.first;
      await loadInk(first.id);
      final ink = _inks[first.id];
      final png = await ThumbnailRenderer.renderPng(
        first,
        ink?.strokes ?? const [],
        pdf: pdf,
        items: ink?.items ?? const [],
        assetFile: assetFile,
      );
      if (png == null) return;
      await _store.writeThumbnail(documentId, Uint8List.fromList(png));
      await FileImage(File(_store.thumbnailFile(documentId).path)).evict();
    } catch (e, st) {
      _log.warning('Thumbnail failed for $documentId', e, st);
    }
  }

  /// Flushes, then releases resources. Safe to call without awaiting.
  /// Saves pending changes, then keeps the document as it is now as a
  /// version named [label]. No save runs while the version is copied.
  Future<void> saveVersion(String label) async {
    final versions = _versions;
    if (versions == null) return;
    await flush();
    while (_flushing != null) {
      await _flushing;
    }
    final run = versions.named(label);
    _flushing = run;
    try {
      await run;
    } finally {
      _flushing = null;
    }
  }

  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await flush();
      await _versions?.closed();
    } finally {
      _saves.unregister(this);
      _autosave.cancel();
      // Only with everything on disk: unsaved pages may still use an image.
      if (_assetsMayBeUnused && !hasUnsavedChanges) await _deleteUnusedAssets();
      await pdf?.dispose();
      for (final old in _retiredPdf) {
        await old.dispose();
      }
      for (final ink in _inks.values) {
        ink.dispose();
      }
      drawing.dispose();
      saveStatus.dispose();
      mergedFromElsewhere.dispose();
      super.dispose();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }
}

/// One entry of a PDF's table of contents.
class OutlineEntry {
  const OutlineEntry({required this.title, required this.pageId, this.children = const []});
  final String title;

  /// The notebook page it points at; null if that page is gone.
  final String? pageId;
  final List<OutlineEntry> children;
}
