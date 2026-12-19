import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/database/app_database.dart';
import '../core/filesystem/app_paths.dart';
import '../core/filesystem/document_store.dart';
import '../core/services/audio_service.dart';
import '../core/services/pencil_events.dart';
import '../core/services/clipboard_service.dart';
import '../core/services/external_opener.dart';
import '../core/filesystem/version_store.dart';
import '../core/services/file_picker_service.dart';
import '../core/services/handwriting_recognizer.dart';
import '../core/services/platform_shortcuts.dart';
import '../core/services/save_coordinator.dart';
import '../core/services/window_service.dart';
import '../features/drawing/tools/tool_settings.dart';
import '../features/editor/application/ink_clip.dart';
import '../features/library/data/preview_service.dart';
import '../features/library/data/document_importer.dart';
import '../features/library/data/library_repository.dart';
import '../features/library/data/library_scanner.dart';
import '../features/library/data/library_sync.dart';
import '../features/pdf_viewer/pdf_import_service.dart';
import '../features/search/handwriting_index.dart';
import '../features/versions/version_service.dart';
import '../features/search/search_repository.dart';
import '../features/settings/settings_repository.dart';
import '../features/updates/update_checker.dart';
import '../features/updates/update_controller.dart';
import '../features/tabs/open_tabs.dart';
import '../core/models/library_models.dart';

/// Dependencies created at startup are injected with overrides in main().
final appPathsProvider = Provider<AppPaths>((ref) => throw UnimplementedError('Overridden in main'));
final databaseProvider = Provider<AppDatabase>((ref) => throw UnimplementedError('Overridden in main'));
final initialPreferencesProvider = Provider<AppPreferences>((ref) => const AppPreferences());

final documentStoreProvider = Provider((ref) => DocumentStore(ref.watch(appPathsProvider)));
final previewServiceProvider = Provider((ref) => PreviewService(ref.watch(documentStoreProvider)));
final searchRepositoryProvider = Provider((ref) => SearchRepository(ref.watch(databaseProvider)));
final settingsRepositoryProvider = Provider((ref) => SettingsRepository(ref.watch(databaseProvider)));
final libraryRepositoryProvider = Provider(
  (ref) => LibraryRepository(
    ref.watch(databaseProvider),
    ref.watch(documentStoreProvider),
    ref.watch(searchRepositoryProvider),
  ),
);
final pdfImportServiceProvider = Provider(
  (ref) => PdfImportService(
    ref.watch(documentStoreProvider),
    ref.watch(libraryRepositoryProvider),
    ref.watch(searchRepositoryProvider),
  ),
);

final filePickerProvider = Provider<FilePickerService>((ref) => const NativeFilePickerService());
final audioServiceProvider = Provider<AudioService>((ref) => const NativeAudioService());

final clipboardServiceProvider = Provider<ClipboardService>((ref) => const NativeClipboardService());

/// Saved versions of documents.
final versionStoreProvider = Provider(
  (ref) => VersionStore(ref.watch(appPathsProvider), ref.watch(documentStoreProvider)),
);

final versionServiceProvider = Provider(
  (ref) => VersionService(
    store: ref.watch(documentStoreProvider),
    versions: ref.watch(versionStoreProvider),
    library: ref.watch(libraryRepositoryProvider),
    search: ref.watch(searchRepositoryProvider),
    handwriting: ref.watch(handwritingIndexerProvider),
  ),
);

/// Copied ink and items, shared by every open notebook.
final inkClipboardProvider = Provider((ref) => InkClipboard());
final windowServiceProvider = Provider<WindowService>((ref) => createWindowService());
final externalOpenerProvider = Provider<ExternalOpener>((ref) => const SystemExternalOpener());
final platformShortcutsProvider = Provider((ref) => PlatformShortcuts.current());
final saveCoordinatorProvider = Provider((ref) => SaveCoordinator());

/// Tool choice persists across documents for the whole app session.
/// Tool settings, custom colours and saved pens are kept between launches
/// (written half a second after the last change).
const openTabsKey = 'openTabs';

/// Documents open in tabs; saved so they come back after a restart.
final openTabsProvider = Provider((ref) {
  final tabs = OpenTabs();
  final repo = ref.watch(settingsRepositoryProvider);
  Timer? pending;
  Future<void> save() => repo.writeValue(openTabsKey, jsonEncode(tabs.toJson()));
  void schedule() {
    pending?.cancel();
    pending = Timer(const Duration(milliseconds: 500), () => unawaited(save().catchError((Object _) {})));
  }

  unawaited(
    repo
        .readValue(openTabsKey)
        .then((raw) {
          if (raw == null) return;
          final json = jsonDecode(raw);
          if (json is Map<String, Object?>) tabs.restore(json);
        })
        .catchError((Object _) {})
        .whenComplete(() => tabs.addListener(schedule)),
  );
  // Tabs of documents that were deleted or put in the trash close.
  final docs = ref
      .watch(libraryRepositoryProvider)
      .watchDocuments(const SectionScope(LibrarySection.all))
      .listen((list) => tabs.removeMissing({for (final d in list) d.id}), onError: (Object _) {});
  ref.onDispose(() {
    unawaited(docs.cancel());
    if (pending?.isActive ?? false) {
      pending!.cancel();
      unawaited(save().catchError((Object _) {}));
    }
    tabs.dispose();
  });
  return tabs;
});

final toolSettingsProvider = Provider((ref) {
  final settings = ToolSettings();
  final repo = ref.watch(settingsRepositoryProvider);
  Timer? pending;
  Future<void> save() => repo.writeValue(toolSettingsKey, jsonEncode(settings.toJson()));
  void schedule() {
    pending?.cancel();
    pending = Timer(const Duration(milliseconds: 500), () => unawaited(save().catchError((Object _) {})));
  }

  unawaited(
    repo
        .readValue(toolSettingsKey)
        .then((raw) {
          if (raw == null) return;
          final json = jsonDecode(raw);
          if (json is Map<String, Object?>) settings.restore(json);
        })
        .catchError((Object _) {}) // unreadable: start with defaults
        .whenComplete(() => settings.addListener(schedule)),
  );
  ref.onDispose(() {
    if (pending?.isActive ?? false) {
      pending!.cancel();
      unawaited(save().catchError((Object _) {}));
    }
    settings.dispose();
  });
  return settings;
});

const toolSettingsKey = 'toolSettings';

class PreferencesNotifier extends Notifier<AppPreferences> {
  @override
  AppPreferences build() => ref.watch(initialPreferencesProvider);

  Future<void> update(AppPreferences Function(AppPreferences) change) async {
    state = change(state);
    await ref.read(settingsRepositoryProvider).save(state);
  }
}

final preferencesProvider = NotifierProvider<PreferencesNotifier, AppPreferences>(PreferencesNotifier.new);

final handwritingRecognizerProvider = Provider<HandwritingRecognizer>((ref) => const NativeHandwritingRecognizer());

/// One background indexer for the app; follows the "Search handwriting"
/// preference.
final handwritingIndexerProvider = Provider((ref) {
  final indexer = HandwritingIndexer(
    store: ref.watch(documentStoreProvider),
    library: ref.watch(libraryRepositoryProvider),
    recognizer: ref.watch(handwritingRecognizerProvider),
    enabled: ref.read(preferencesProvider).searchHandwriting,
  );
  ref.listen(preferencesProvider.select((p) => p.searchHandwriting), (_, on) => indexer.enabled = on);
  ref.onDispose(indexer.dispose);
  return indexer;
});

final documentImporterProvider = Provider(
  (ref) => DocumentImporter(
    store: ref.watch(documentStoreProvider),
    library: ref.watch(libraryRepositoryProvider),
    search: ref.watch(searchRepositoryProvider),
    saves: ref.watch(saveCoordinatorProvider),
    tools: ref.watch(toolSettingsProvider),
  ),
);

/// Whether the welcome tour may show on first launch (off in tests).
final welcomeOnFirstRunProvider = Provider<bool>((ref) => true);

/// Keeps the database in step with the library's files.
final libraryScannerProvider = Provider(
  (ref) => LibraryScanner(
    store: ref.watch(documentStoreProvider),
    library: ref.watch(libraryRepositoryProvider),
    search: ref.watch(searchRepositoryProvider),
    stampsFile: File(p.join(ref.watch(appPathsProvider).databaseDir.path, 'library_index.json')),
    handwriting: ref.read(preferencesProvider).searchHandwriting,
  ),
);

/// The chosen library folder that could not be found at launch (shown so
/// the user can find it again), or null.
final missingLibraryLocationProvider = Provider<String?>((ref) => null);

/// Restarts the app's state on the library folder saved in settings.
/// Provided by main; unavailable in tests.
final relaunchLibraryProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => throw UnsupportedError('Relaunch is provided by main'),
);

final librarySyncProvider = Provider((ref) {
  final sync = LibrarySync(
    paths: ref.watch(appPathsProvider),
    scanner: ref.watch(libraryScannerProvider),
    library: ref.watch(libraryRepositoryProvider),
    settings: ref.watch(settingsRepositoryProvider),
    missingLocation: ref.watch(missingLibraryLocationProvider),
  );
  ref.onDispose(sync.dispose);
  return sync;
});

/// Apple Pencil double-taps, with the action set in iPad Settings.
final pencilTapsProvider = Provider<Stream<String>>((ref) => PencilEvents.instance.taps);

/// How the update check reaches GitHub; replaced in tests.
final updateFetchProvider = Provider<UpdateFetch>((ref) => UpdateChecker.fetchFromGitHub);

final updateControllerProvider = Provider((ref) {
  final controller = UpdateController(
    UpdateChecker(fetch: ref.watch(updateFetchProvider)),
    ref.watch(settingsRepositoryProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});
