import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/help/help_flows.dart';
import 'config/app_config.dart';
import 'menu/app_commands.dart';
import 'menu/app_menu_bar.dart';
import 'providers.dart';
import 'router.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

class PapyrApp extends ConsumerStatefulWidget {
  const PapyrApp({super.key, this.syncLibrary = false});

  /// Keep the index in step with the library folder (off in widget tests,
  /// which drive their own library).
  final bool syncLibrary;

  @override
  ConsumerState<PapyrApp> createState() => _PapyrAppState();
}

class _PapyrAppState extends ConsumerState<PapyrApp> {
  late final GoRouter _router = createRouter();
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final saves = ref.read(saveCoordinatorProvider);
    // Flush unsaved ink/text whenever the app loses focus or is about to quit.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.syncLibrary) unawaited(ref.read(librarySyncProvider).scanNow());
      },
      onInactive: () => unawaited(saves.flushAll()),
      onHide: () => unawaited(saves.flushAll()),
      onPause: () => unawaited(saves.flushAll()),
      onExitRequested: () async {
        await saves.flushAll();
        return AppExitResponse.exit;
      },
    );
    if (ref.read(welcomeOnFirstRunProvider)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(
          HelpFlows.welcomeOnFirstLaunch(
            () => _router.routerDelegate.navigatorKey.currentContext,
            ref.read(settingsRepositoryProvider),
            ref.read(libraryRepositoryProvider),
            ref.read(commandRegistryProvider),
          ).catchError((Object _) {}),
        ),
      );
    }
    if (widget.syncLibrary) {
      final library = ref.read(libraryRepositoryProvider);
      unawaited(
        () async {
          await ref.read(librarySyncProvider).start();
          await library.purgeExpiredTrash();
        }().catchError((Object _) {}),
      );
    }
    // Catch up on handwriting search once startup has settled.
    final handwriting = ref.read(handwritingIndexerProvider);
    if (handwriting.enabled) {
      unawaited(handwriting.scheduleAll(delay: const Duration(seconds: 8)).catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(preferencesProvider.select((p) => p.themeMode));
    return MaterialApp.router(
      title: AppConfig.name,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: _router,
      builder: (context, child) {
        final app = AppMenuBar(
          navigatorContext: () => _router.routerDelegate.navigatorKey.currentContext,
          child: child ?? const SizedBox(),
        );
        return Platform.isIOS ? _TabletFrame(child: app) : app;
      },
    );
  }
}

/// On iPad: keeps the app clear of the status bar and home indicator, with
/// the status bar drawn to match the theme.
class _TabletFrame extends StatelessWidget {
  const _TabletFrame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: context.colors.sidebar,
        child: SafeArea(child: child),
      ),
    );
  }
}
