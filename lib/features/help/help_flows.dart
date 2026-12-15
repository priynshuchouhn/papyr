import 'package:flutter/material.dart';

import '../../app/menu/app_commands.dart';
import '../../features/library/data/library_repository.dart';
import '../../features/settings/settings_repository.dart';
import 'help_content.dart';
import 'help_dialog.dart';
import 'welcome_dialog.dart';

/// Help, the shortcut list and the welcome tour, reachable from anywhere.
abstract final class HelpFlows {
  static const _seenKey = 'welcomeSeen';

  static Future<void> help(BuildContext context) => showHelp(context);

  static Future<void> shortcuts(BuildContext context) => showHelp(context, topic: HelpTopics.shortcutsId);

  /// The tour; its last buttons run New Notebook or Import where the
  /// screen behind offers them.
  static Future<void> welcome(BuildContext context, CommandRegistry commands) async {
    final choice = await showWelcome(context);
    final command = switch (choice) {
      WelcomeChoice.newNotebook => AppCommand.newNotebook,
      WelcomeChoice.import => AppCommand.importPdf,
      WelcomeChoice.explore || null => null,
    };
    if (command != null && commands.isAvailable(command)) commands.invoke(command);
  }

  /// Shows the tour once, on the first launch with an empty library.
  static Future<void> welcomeOnFirstLaunch(
    BuildContext? Function() context,
    SettingsRepository settings,
    LibraryRepository library,
    CommandRegistry commands,
  ) async {
    if (await settings.readValue(_seenKey) != null) return;
    // Remembered first, so it never shows twice even if the app quits now.
    await settings.writeValue(_seenKey, 'true');
    if ((await library.allDocuments()).isNotEmpty) return;
    final ctx = context();
    if (ctx == null || !ctx.mounted) return;
    await welcome(ctx, commands);
  }
}
