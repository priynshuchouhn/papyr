import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:pdfrx/pdfrx.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/database/app_database.dart';
import 'core/filesystem/app_paths.dart';
import 'core/services/folder_access.dart';
import 'core/services/logging_service.dart';
import 'features/library/data/library_location.dart';
import 'features/settings/settings_repository.dart';

final _log = Logger('main');

Future<void> main() async {
  final started = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();

  final local = await AppPaths.resolve();
  await LoggingService.start(local.logsDir);
  FlutterError.onError = (details) {
    _log.severe('Flutter error: ${details.exceptionAsString()}', details.exception, details.stack);
    if (kDebugMode) FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _log.severe('Uncaught error', error, stack);
    return true;
  };

  final db = AppDatabase.open(local.databaseFile);
  final prefs = await SettingsRepository(db).load();
  unawaited(pdfrxFlutterInitialize());
  final first = await _Launch.resolve(local, db);

  // Housekeeping off the startup path.
  unawaited(
    () async {
      if (await local.tempDir.exists()) {
        await for (final f in local.tempDir.list()) {
          await f.delete(recursive: true);
        }
      }
    }().catchError((Object e, StackTrace st) => _log.warning('Housekeeping failed', e, st)),
  );

  runApp(_PapyrRoot(local: local, db: db, prefs: prefs, first: first));
  WidgetsBinding.instance.addPostFrameCallback((_) => _log.info('First frame after ${started.elapsedMilliseconds} ms'));
}

/// Which library folder to open.
class _Launch {
  const _Launch(this.paths, this.missing);
  final AppPaths paths;
  final String? missing;

  static Future<_Launch> resolve(AppPaths local, AppDatabase db) async {
    final location = LibraryLocation(SettingsRepository(db), const NativeFolderAccess());
    final found = await location.resolve();
    if (found.missing) {
      final where = await location.displayPath();
      _log.warning('Library folder not found: $where');
      return _Launch(local, where ?? 'the chosen folder');
    }
    return _Launch(local.withLibrary(found.dir), null);
  }
}

/// Holds the app's providers, and builds them afresh when the library moves
/// to another folder.
class _PapyrRoot extends StatefulWidget {
  const _PapyrRoot({required this.local, required this.db, required this.prefs, required this.first});

  final AppPaths local;
  final AppDatabase db;
  final AppPreferences prefs;
  final _Launch first;

  @override
  State<_PapyrRoot> createState() => _PapyrRootState();
}

class _PapyrRootState extends State<_PapyrRoot> {
  late ProviderContainer _container = _make(widget.first, widget.prefs);
  var _generation = 0;

  ProviderContainer _make(_Launch launch, AppPreferences prefs) {
    final container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(launch.paths),
        databaseProvider.overrideWithValue(widget.db),
        initialPreferencesProvider.overrideWithValue(prefs),
        missingLibraryLocationProvider.overrideWithValue(launch.missing),
        relaunchLibraryProvider.overrideWithValue(_relaunch),
      ],
    );
    _log.info('Library: ${launch.paths.libraryRoot.path}');
    return container;
  }

  Future<void> _relaunch() async {
    final old = _container;
    await old.read(saveCoordinatorProvider).flushAll();
    final prefs = old.read(preferencesProvider);
    final next = await _Launch.resolve(widget.local, widget.db);
    if (!mounted) return;
    setState(() {
      _container = _make(next, prefs);
      _generation++;
    });
    // After the old widgets are gone.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    key: ValueKey(_generation),
    container: _container,
    child: const PapyrApp(syncLibrary: true),
  );
}
