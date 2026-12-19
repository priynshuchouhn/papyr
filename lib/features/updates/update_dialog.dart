import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_config.dart';
import '../../app/providers.dart';
import '../../app/theme/tokens.dart';
import '../../shared/widgets/dialogs.dart';
import 'update_checker.dart';
import 'update_controller.dart';

/// Checks now and says what was found. Used by the menu and the sidebar.
Future<void> checkForUpdates(BuildContext context, WidgetRef ref) async {
  final updates = ref.read(updateControllerProvider);
  if (updates.status != UpdateStatus.available) {
    await runWithProgress(context, 'Checking for updates…', updates.check);
  }
  if (!context.mounted) return;
  switch (updates.status) {
    case UpdateStatus.available:
      await showUpdateDialog(context, ref, updates.available!);
    case UpdateStatus.failed:
      showMessage(context, updates.error ?? 'Could not check for updates.');
    default:
      showMessage(context, '${AppConfig.name} ${updates.currentVersion} is the newest version.');
  }
}

Future<void> showUpdateDialog(BuildContext context, WidgetRef ref, UpdateInfo info) {
  final opener = ref.read(externalOpenerProvider);
  final current = ref.read(updateControllerProvider).currentVersion;
  final download = info.download;
  final how = Platform.isMacOS
      ? 'Open the downloaded file and drag Papyr to Applications, replacing the old one.'
      : Platform.isWindows
      ? 'Close Papyr, then run the downloaded installer.'
      : 'The release page explains how to install it.';
  return showDialog<void>(
    context: context,
    builder: (context) {
      final c = context.colors;
      return AlertDialog(
        title: Text('${AppConfig.name} ${info.version} is available'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('You have $current. $how Your notebooks stay as they are.'),
              if (info.notes.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text("What's new", style: context.text.labelMedium),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 200),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(Radii.sm),
                    border: Border.all(color: c.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      info.notes,
                      style: context.text.bodySmall?.copyWith(color: c.textSecondary, height: 1.45),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Later')),
          if (download != null)
            TextButton(onPressed: () => opener.openUrl(info.page), child: const Text('Release Page')),
          FilledButton(
            autofocus: true,
            onPressed: () {
              Navigator.of(context).pop();
              opener.openUrl(download ?? info.page);
            },
            child: Text(download != null ? 'Download' : 'Open Release Page'),
          ),
        ],
      );
    },
  );
}
