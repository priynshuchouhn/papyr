import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import '../../../core/filesystem/app_paths.dart';
import '../../settings/settings_repository.dart';
import 'library_repository.dart';
import 'library_scanner.dart';

final _log = Logger('LibrarySync');

/// Keeps this device's index in step with the library folder: once at
/// launch, and — when the library is in a folder the user chose (usually a
/// synced one) — whenever files change there, with a slow poll as backstop
/// for sync clients whose changes the file watcher misses.
class LibrarySync extends ChangeNotifier {
  LibrarySync({
    required this.paths,
    required this.scanner,
    required this.library,
    required this.settings,
    this.missingLocation,
    this.pollEvery = const Duration(seconds: 30),
  });

  final AppPaths paths;
  final LibraryScanner scanner;
  final LibraryRepository library;
  final SettingsRepository settings;
  final Duration pollEvery;

  /// The chosen library folder that could not be found at launch, if any.
  final String? missingLocation;

  static const _filesWrittenKey = 'libraryFilesWritten';

  final _changes = StreamController<ScanResult>.broadcast();
  Timer? _poll;
  Timer? _debounce;
  StreamSubscription<FileSystemEvent>? _watch;
  bool _disposed = false;

  bool scanning = false;
  DateTime? lastScan;
  Object? lastError;

  /// Documents that arrived, changed or left in a scan.
  Stream<ScanResult> get changes => _changes.stream;

  bool get watching => paths.libraryIsElsewhere;

  Future<void> start() async {
    // Libraries from before folder sync get their folder and placement files once.
    if (await settings.readValue(_filesWrittenKey) == null) {
      await library.writeAllLibraryFiles();
      await settings.writeValue(_filesWrittenKey, 'true');
    }
    await scanNow();
    if (_disposed || !watching) return;
    _poll = Timer.periodic(pollEvery, (_) => unawaited(scanNow()));
    try {
      _watch = paths.libraryRoot.watch(recursive: true).listen((e) {
        if (e.path.contains('.part-') || e.path.endsWith('.tmp')) return; // our own writes in progress
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 1500), () => unawaited(scanNow()));
      }, onError: (Object e) => _log.fine('Library watch stopped: $e'));
    } on Object catch (e) {
      _log.fine('Library folder cannot be watched; polling only: $e');
    }
  }

  Future<ScanResult?> scanNow() async {
    if (_disposed) return null;
    scanning = true;
    notifyListeners();
    try {
      final result = await scanner.scan();
      lastError = null;
      if (!result.isEmpty && !_disposed) _changes.add(result);
      return result;
    } catch (e, st) {
      lastError = e;
      _log.warning('Library scan failed', e, st);
      return null;
    } finally {
      scanning = false;
      lastScan = DateTime.now();
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _debounce?.cancel();
    unawaited(_watch?.cancel());
    unawaited(_changes.close());
    super.dispose();
  }
}
