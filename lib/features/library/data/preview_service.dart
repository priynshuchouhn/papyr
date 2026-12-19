import 'dart:async';

import 'package:logging/logging.dart';

import '../../../core/filesystem/document_store.dart';
import '../../editor/application/thumbnail_renderer.dart';

final _log = Logger('PreviewService');

/// Makes the library preview of a document that has none yet: a PDF that
/// was imported but never written on, a notebook that arrived through a
/// synced folder, a document from an older version.
///
/// Previews are drawn one at a time so that opening a large library never
/// slows the app down, and a document that cannot be drawn is not tried
/// again until the app restarts.
class PreviewService {
  PreviewService(this._store);

  final DocumentStore _store;
  final _pending = <String, Future<bool>>{};
  final _failed = <String>{};
  Future<void> _queue = Future.value();

  /// Completes with true once [docId] has a preview on disk.
  Future<bool> ensure(String docId) {
    if (_failed.contains(docId)) return Future.value(false);
    return _pending[docId] ??= _enqueue(docId);
  }

  Future<bool> _enqueue(String docId) {
    final done = Completer<bool>();
    _queue = _queue.then((_) async {
      var ok = false;
      try {
        ok = await _store.thumbnailFile(docId).exists() || await ThumbnailRenderer.writeFor(_store, docId);
      } catch (e, st) {
        _log.warning('Preview failed for $docId', e, st);
      }
      if (!ok) _failed.add(docId);
      unawaited(_pending.remove(docId));
      done.complete(ok);
    });
    return done.future;
  }
}
