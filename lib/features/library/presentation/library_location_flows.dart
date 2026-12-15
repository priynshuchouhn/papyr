import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/filesystem/app_paths.dart';
import '../../../core/services/folder_access.dart';
import '../../../shared/widgets/dialogs.dart';
import '../data/library_location.dart';

final folderAccessProvider = Provider<FolderAccess>((ref) => const NativeFolderAccess());

final libraryLocationProvider = Provider(
  (ref) => LibraryLocation(ref.watch(settingsRepositoryProvider), ref.watch(folderAccessProvider)),
);

/// Moving the library to a folder the user picks (to sync it through
/// iCloud Drive, Dropbox or OneDrive), and back to this device.
class LibraryLocationFlows {
  LibraryLocationFlows(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  AppPaths get _paths => ref.read(appPathsProvider);

  Future<void> chooseFolder() async {
    final picked = await ref
        .read(filePickerProvider)
        .pickDirectory(title: 'Choose a folder for your library — for example in iCloud Drive or Dropbox');
    if (picked == null || !context.mounted) return;
    final target = await LibraryLocation.inspect(picked);
    if (!context.mounted) return;
    final paths = _paths;
    if (p.equals(target.dir.path, paths.libraryRoot.path)) {
      showMessage(context, 'Your library is already in that folder.');
      return;
    }
    if (p.isWithin(paths.root.path, target.dir.path) ||
        p.equals(paths.root.path, target.dir.path) ||
        p.isWithin(paths.libraryRoot.path, target.dir.path)) {
      showMessage(context, 'Choose a folder outside Papyr’s own data folder.');
      return;
    }
    final count = await LibraryLocation.countDocuments(paths.libraryRoot);
    if (!context.mounted) return;
    final where = target.dir.path;
    final ok = await showConfirmDialog(
      context,
      title: target.hasLibrary ? 'Use the library in this folder?' : 'Move your library?',
      message: [
        if (target.hasLibrary)
          'This folder already holds a Papyr library with ${_docs(target.documents)}. '
              'Your ${_docs(count)} will be added to it.'
        else
          'Papyr will copy your ${_docs(count)} into “$where”.',
        if (!paths.libraryIsElsewhere) 'Once every copy is checked, they are removed from this device’s own folder.',
        'To use the same library on another device, choose this folder there too.',
      ].join('\n\n'),
      confirmLabel: target.hasLibrary ? 'Use This Library' : 'Move Library',
    );
    if (!ok || !context.mounted) return;
    await _moveTo(target.dir, removeOld: !paths.libraryIsElsewhere);
  }

  /// Copies the library back into this device's own folder and stops
  /// using the chosen one (which is left as it is, for other devices).
  Future<void> useLocalFolder() async {
    final paths = _paths;
    if (!paths.libraryIsElsewhere) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Keep the library on this device only?',
      message:
          'Papyr will copy the library to this device and stop using “${paths.libraryRoot.path}”. '
          'The folder and its documents are left as they are, so other devices can keep using them.',
      confirmLabel: 'Copy and Stop Syncing',
    );
    if (!ok || !context.mounted) return;
    await _moveTo(null, removeOld: false);
  }

  /// Opens the saved library folder again (after it was missing at launch).
  Future<void> retry() => ref.read(relaunchLibraryProvider)();

  Future<void> _moveTo(Directory? dir, {required bool removeOld}) async {
    final paths = _paths;
    final location = ref.read(libraryLocationProvider);
    await ref.read(saveCoordinatorProvider).flushAll();
    if (!context.mounted) return;
    try {
      final moved = await runWithProgress(context, 'Copying your library…', () async {
        final copied = await LibraryLocation.copyLibrary(paths, dir ?? paths.root);
        if (dir == null) {
          await location.useDefault();
        } else {
          await location.choose(dir);
        }
        if (removeOld) await LibraryLocation.removeCopied(paths, copied);
        return true;
      });
      if (moved != true) return;
    } catch (e, st) {
      if (context.mounted) {
        showError(context, e is AppException ? e : StorageException('The library could not be moved.', cause: e), st);
      }
      return;
    }
    await ref.read(relaunchLibraryProvider)();
  }

  static String _docs(int n) => n == 1 ? '1 document' : '$n documents';
}
