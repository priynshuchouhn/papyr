import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../core/filesystem/version_store.dart';
import '../../core/filesystem/document_store.dart';
import '../../core/services/save_coordinator.dart';
import '../../core/utils/debouncer.dart';
import '../../core/models/save_status.dart';
import '../library/data/library_repository.dart';
import '../search/search_repository.dart';
import 'markdown_syntax.dart';

final _log = Logger('NoteSession');

/// One open typed note: loads, autosaves, indexes for search.
class NoteSession extends ChangeNotifier {
  NoteSession({
    required this.documentId,
    required this._store,
    required this._library,
    required this._search,
    required this._saves,
    VersionStore? versions,
    Duration autosaveDelay = const Duration(milliseconds: 800),
  }) : _versions = versions == null ? null : VersionTimer(versions, documentId) {
    _autosave = Debouncer(delay: autosaveDelay, maxDelay: const Duration(seconds: 5), action: flush);
    _saves.register(this, flush);
  }

  final String documentId;
  final DocumentStore _store;
  final LibraryRepository _library;
  final SearchRepository _search;
  final SaveCoordinator _saves;
  final VersionTimer? _versions;
  late final Debouncer _autosave;

  String _title = '';
  String _markdown = '';
  bool _loaded = false;
  bool _dirty = false;
  bool _closed = false;
  Object? loadError;
  Future<void>? _flushing;

  final ValueNotifier<SaveStatus> saveStatus = ValueNotifier(SaveStatus.saved);

  bool get isLoaded => _loaded;
  String get title => _title;
  String get markdown => _markdown;

  Future<void> open() async {
    try {
      final manifest = await _store.readManifest(documentId);
      _title = manifest.title;
      _markdown = await _store.readNote(documentId);
      _seen = await _stampOf(_store.noteFile(documentId));
      _loaded = true;
      unawaited(_library.markOpened(documentId));
    } catch (e, st) {
      _log.severe('Failed to open note $documentId', e, st);
      loadError = e;
    }
    if (!_closed) notifyListeners();
  }

  void updateText(String markdown) {
    if (markdown == _markdown) return;
    _markdown = markdown;
    _dirty = true;
    saveStatus.value = SaveStatus.pending;
    _autosave.schedule();
  }

  Future<void> rename(String title) async {
    final clean = title.trim();
    if (clean.isEmpty || clean == _title) return;
    _title = clean;
    await _library.renameDocument(documentId, clean);
    await _search.indexDocument(documentId, title: clean, body: MarkdownSyntax.toPlainText(_markdown));
  }

  Future<void> flush() async {
    while (_flushing != null) {
      await _flushing;
    }
    if (!_dirty || !_loaded) return;
    final run = () async {
      await _versions?.beforeSave();
      await _doFlush();
      await _versions?.afterSave();
    }();
    _flushing = run;
    _saves.track(run);
    try {
      await run;
    } finally {
      _flushing = null;
    }
  }

  // ------------------------------------------- changes from other devices

  /// The note file as last read or written here.
  String? _seen;

  /// Counts saves made over a version changed elsewhere; the editor says so.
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

  Future<bool> changedElsewhere() async => _seen != null && await _stampOf(_store.noteFile(documentId)) != _seen;

  /// With nothing unsaved here: takes the text as another device saved it.
  /// Returns whether it changed.
  Future<bool> reloadFromDisk() async {
    if (!_loaded || _dirty || _flushing != null || !await changedElsewhere()) return false;
    final String text;
    final String title;
    try {
      text = await _store.readNote(documentId);
      title = (await _store.readManifest(documentId)).title;
    } catch (e) {
      return false; // mid-sync; the next change tries again
    }
    if (_dirty) return false;
    _seen = await _stampOf(_store.noteFile(documentId));
    if (text == _markdown && title == _title) return false;
    _markdown = text;
    _title = title;
    if (!_closed) notifyListeners();
    return true;
  }

  Future<void> _doFlush() async {
    _autosave.cancel();
    final text = _markdown;
    _dirty = false;
    saveStatus.value = SaveStatus.saving;
    try {
      if (await changedElsewhere()) {
        // Changed on another device meanwhile: theirs is kept as a version.
        try {
          await _versions?.named('Changes from another device');
        } catch (e, st) {
          _log.warning('Could not keep the other version of $documentId', e, st);
        }
        mergedFromElsewhere.value++;
      }
      await _store.writeNote(documentId, text);
      _seen = await _stampOf(_store.noteFile(documentId));
      await _search.indexDocument(documentId, title: _title, body: MarkdownSyntax.toPlainText(text));
      await _library.recordSave(documentId, excerpt: MarkdownSyntax.excerpt(text));
      saveStatus.value = _dirty ? SaveStatus.pending : SaveStatus.saved;
    } catch (e, st) {
      _log.severe('Saving note $documentId failed', e, st);
      _dirty = true;
      saveStatus.value = SaveStatus.failed;
      if (!_closed) _autosave.schedule();
    }
  }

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
    if (_closed) return;
    _closed = true;
    try {
      await flush();
      await _versions?.closed();
    } finally {
      _autosave.cancel();
      _saves.unregister(this);
      saveStatus.dispose();
      mergedFromElsewhere.dispose();
      super.dispose();
    }
  }
}
