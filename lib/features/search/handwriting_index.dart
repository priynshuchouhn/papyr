import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:logging/logging.dart';

import '../../core/filesystem/document_store.dart';
import '../../core/models/document_kind.dart';
import '../../core/models/page_spec.dart';
import '../../core/services/handwriting_recognizer.dart';
import '../drawing/model/page_item.dart';
import '../drawing/model/stroke.dart';
import '../drawing/render/stroke_painting.dart';
import '../library/data/library_repository.dart';

final _log = Logger('HandwritingIndex');

/// A line of handwriting recognised on a page, in page points.
class OcrLine {
  const OcrLine(this.text, this.rect);
  final String text;
  final Rect rect;
}

/// What was recognised on a page, and for which state of its ink file.
class PageOcr {
  const PageOcr(this.stamp, this.lines);
  final String stamp;
  final List<OcrLine> lines;

  static const schema = 1;

  String get text => lines.map((l) => l.text).join('\n');

  Map<String, Object?> toJson() => {
    'schema': schema,
    'stamp': stamp,
    'lines': [
      for (final l in lines)
        {
          'text': l.text,
          'rect': [
            for (final v in [l.rect.left, l.rect.top, l.rect.width, l.rect.height]) (v * 10).round() / 10,
          ],
        },
    ],
  };

  /// Null for a file from another version or a damaged one; it is rebuilt.
  static PageOcr? fromJson(Map<String, Object?> json) {
    if (json['schema'] != schema || json['stamp'] is! String) return null;
    final lines = <OcrLine>[];
    for (final raw in (json['lines'] as List?) ?? const []) {
      if (raw is! Map || raw['text'] is! String) continue;
      final r = (raw['rect'] as List?)?.cast<num>();
      lines.add(
        OcrLine(
          raw['text'] as String,
          r == null || r.length != 4
              ? Rect.zero
              : Rect.fromLTWH(r[0].toDouble(), r[1].toDouble(), r[2].toDouble(), r[3].toDouble()),
        ),
      );
    }
    return PageOcr(json['stamp'] as String, lines);
  }

  static String textOf(Map<String, Object?> json) => fromJson(json)?.text ?? '';
}

/// Draws a page's ink, alone on white, for the recogniser. Highlighter is
/// left out: it marks text rather than being text.
abstract final class HandwritingImage {
  /// Longest side of the picture, in pixels.
  static const maxPixels = 2400;

  static Future<(Uint8List, Size)> render(PageSpec spec, List<Stroke> strokes) async {
    final scale = math.min(2.5, maxPixels / math.max(spec.width, spec.height));
    final w = (spec.width * scale).ceil(), h = (spec.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFFFFFFF))
      ..scale(scale);
    StrokePainting.paintAll(canvas, strokes.where((s) => s.tool != StrokeTool.highlighter).toList());
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return (data!.buffer.asUint8List(), Size(spec.width, spec.height));
    } finally {
      image.dispose();
      picture.dispose();
    }
  }
}

/// Keeps a notebook's search text current: text boxes immediately, and
/// handwriting by recognising each page in the background whenever its ink
/// file changed since it was last read.
class HandwritingIndexer {
  HandwritingIndexer({
    required this._store,
    required this._library,
    required this._recognizer,
    bool enabled = true,
    this.settleDelay = const Duration(seconds: 3),
    this.pageGap = const Duration(milliseconds: 150),
  }) : _enabled = enabled; // ignore: prefer_initializing_formals

  final DocumentStore _store;
  final LibraryRepository _library;
  final HandwritingRecognizer _recognizer;

  /// Wait after the last change before recognising, so pages are not read
  /// while someone is still writing.
  final Duration settleDelay;

  /// Pause between pages, to stay out of the way of drawing.
  final Duration pageGap;

  bool _enabled;
  bool get enabled => _enabled && _recognizer.isAvailable;

  final _queue = <String>{}; // insertion-ordered
  final _timers = <String, Timer>{};
  Future<void>? _running;
  Future<void>? _rescan;
  bool _disposed = false;

  /// Turns recognition on or off. Off also takes handwriting out of search.
  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    _rescan = scheduleAll(refresh: true).catchError((Object e) => _log.warning('Rescan failed: $e'));
  }

  /// Called after a notebook saved. Text boxes are re-indexed now; changed
  /// handwriting is recognised once writing has paused.
  Future<void> documentSaved(String docId, {required bool textChanged, required bool inkChanged}) async {
    if (textChanged) await refreshText(docId);
    if (inkChanged && enabled) schedule(docId, delay: settleDelay);
  }

  void schedule(String docId, {Duration delay = Duration.zero}) {
    if (_disposed) return;
    _timers.remove(docId)?.cancel();
    if (delay == Duration.zero) {
      _enqueue(docId);
    } else {
      _timers[docId] = Timer(delay, () {
        _timers.remove(docId);
        _enqueue(docId);
      });
    }
  }

  /// Checks every notebook and PDF (cheap when nothing changed).
  /// With [refresh], each notebook's search text is rebuilt even if no
  /// page needs reading (after the setting changed).
  Future<void> scheduleAll({Duration delay = Duration.zero, bool refresh = false}) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final docs = await _library.allDocuments();
    for (final d in docs) {
      if (d.trashedAt != null || d.kind == DocumentKind.note) continue;
      if (refresh) _refresh.add(d.id);
      schedule(d.id);
    }
  }

  final _refresh = <String>{};

  void _enqueue(String docId) {
    _queue.add(docId);
    _running ??= _drain().whenComplete(() => _running = null);
  }

  /// Completes when the queue is empty (for tests and shutdown).
  Future<void> idle() async {
    await _rescan;
    while (_running != null || _timers.isNotEmpty) {
      await (_running ?? Future<void>.delayed(const Duration(milliseconds: 20)));
    }
  }

  Future<void> _drain() async {
    while (_queue.isNotEmpty && !_disposed) {
      final docId = _queue.first;
      _queue.remove(docId);
      try {
        await _indexDocument(docId);
      } catch (e, st) {
        _log.warning('Indexing handwriting of $docId failed', e, st);
      }
    }
  }

  Future<void> _indexDocument(String docId) async {
    if (!await _store.dir(docId).exists()) return;
    final manifest = await _store.readManifest(docId);
    var changed = false;
    if (enabled) {
      for (final spec in manifest.pages) {
        if (_disposed) return;
        final stamp = await _store.inkStamp(docId, spec.id);
        final cached = await _readCached(docId, spec.id);
        if (cached?.stamp == stamp) continue;
        final strokes = await _store.readPage(docId, spec.id, InkCodec.decode) ?? const <Stroke>[];
        final lines = strokes.any((s) => s.tool != StrokeTool.highlighter) ? await _recognize(spec, strokes) : null;
        if (lines == null && strokes.isNotEmpty) continue; // recognition failed; retried next time
        await _store.writeOcr(docId, spec.id, PageOcr(stamp, lines ?? const []).toJson());
        changed = true;
        await Future<void>.delayed(pageGap);
      }
    }
    if (_refresh.remove(docId) | changed || !enabled) await refreshText(docId);
  }

  Future<PageOcr?> _readCached(String docId, String pageId) async {
    try {
      return await _store.readOcr<PageOcr?>(docId, pageId, PageOcr.fromJson);
    } catch (_) {
      return null;
    }
  }

  Future<List<OcrLine>?> _recognize(PageSpec spec, List<Stroke> strokes) async {
    try {
      final (png, page) = await HandwritingImage.render(spec, strokes);
      final found = await _recognizer.recognize(png);
      return [
        for (final l in found)
          OcrLine(
            l.text.trim(),
            Rect.fromLTWH(
              l.box.left * page.width,
              l.box.top * page.height,
              l.box.width * page.width,
              l.box.height * page.height,
            ),
          ),
      ];
    } catch (e, st) {
      _log.warning('Recognising page ${spec.id} failed', e, st);
      return null;
    }
  }

  /// Rewrites the notebook's searchable text from its text boxes and, when
  /// enabled, its recognised handwriting, page by page in order.
  Future<void> refreshText(String docId) => DocumentText.refresh(_store, _library, docId, handwriting: enabled);

  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _queue.clear();
  }
}

/// Builds the searchable text of a notebook from what is on disk.
abstract final class DocumentText {
  static Future<void> refresh(
    DocumentStore store,
    LibraryRepository library,
    String docId, {
    required bool handwriting,
  }) async {
    if (!await store.dir(docId).exists()) return;
    final manifest = await store.readManifest(docId);
    final boxes = await store.readAllItems(docId, ItemCodec.textOf);
    final ink = handwriting ? await store.readAllOcr(docId, PageOcr.textOf) : const <String, String>{};
    final body = [
      for (final p in manifest.pages) ...[?boxes[p.id], ?ink[p.id]],
    ].where((t) => t.trim().isNotEmpty).join('\n');
    await library.indexPageText(docId, title: manifest.title, text: body);
  }
}
