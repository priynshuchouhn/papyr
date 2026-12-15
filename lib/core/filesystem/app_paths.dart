import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Resolved locations of all application data. Created once at startup.
class AppPaths {
  AppPaths(this.root, {Directory? library}) : libraryRoot = library ?? root;

  /// Root of this device's app data (Application Support on macOS, AppData
  /// on Windows): database, versions, logs, temporary files.
  final Directory root;

  /// Where documents and folders live: [root], or a folder the user chose
  /// (often in iCloud Drive, Dropbox or OneDrive, to sync devices).
  final Directory libraryRoot;

  bool get libraryIsElsewhere => !p.equals(libraryRoot.path, root.path);

  AppPaths withLibrary(Directory? library) => AppPaths(root, library: library);

  Directory get databaseDir => Directory(p.join(root.path, 'database'));
  File get databaseFile => File(p.join(databaseDir.path, 'app.sqlite'));
  Directory get documentsDir => Directory(p.join(libraryRoot.path, 'documents'));

  /// One small file per folder, so the folder list travels with the
  /// documents when the library is in a synced folder.
  Directory get foldersDir => Directory(p.join(libraryRoot.path, 'folders'));
  Directory get backupsDir => Directory(p.join(root.path, 'backups'));
  Directory get versionsDir => Directory(p.join(root.path, 'versions'));
  Directory get logsDir => Directory(p.join(root.path, 'logs'));
  Directory get tempDir => Directory(p.join(root.path, 'tmp'));

  Directory documentDir(String documentId) => Directory(p.join(documentsDir.path, documentId));

  static Future<AppPaths> resolve() async {
    final support = await getApplicationSupportDirectory();
    final paths = AppPaths(support);
    await paths.ensureCreated();
    return paths;
  }

  Future<void> ensureCreated() async {
    for (final dir in [databaseDir, documentsDir, foldersDir, backupsDir, versionsDir, logsDir, tempDir]) {
      await dir.create(recursive: true);
    }
  }
}
