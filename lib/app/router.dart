import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/models/library_models.dart';
import '../features/editor/presentation/editor_screen.dart';
import '../features/library/presentation/home_shell.dart';
import '../features/library/presentation/library_workspace.dart';
import '../features/notes/note_editor_screen.dart';
import '../features/search/search_view.dart';
import '../features/settings/settings_screen.dart';

GoRouter createRouter() => GoRouter(
  initialLocation: '/library/all',
  routes: [
    GoRoute(path: '/', redirect: (_, _) => '/library/all'),
    ShellRoute(
      builder: (context, state, child) => HomeShell(location: state.uri.path, child: child),
      routes: [
        GoRoute(
          path: '/library/:section',
          pageBuilder: (context, state) {
            final section = LibrarySection.values.firstWhere(
              (s) => s.name == state.pathParameters['section'],
              orElse: () => LibrarySection.all,
            );
            return NoTransitionPage(child: LibraryWorkspace(scope: SectionScope(section)));
          },
        ),
        GoRoute(
          path: '/folder/:id',
          pageBuilder: (context, state) =>
              NoTransitionPage(child: LibraryWorkspace(scope: FolderScope(state.pathParameters['id']!))),
        ),
        GoRoute(
          path: '/search',
          pageBuilder: (_, _) => const NoTransitionPage(child: SearchView()),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (_, _) => const NoTransitionPage(child: SettingsScreen()),
        ),
      ],
    ),
    GoRoute(
      path: '/notebook/:id',
      pageBuilder: (context, state) => _fade(state, NotebookEditorScreen(documentId: state.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/note/:id',
      pageBuilder: (context, state) => _fade(state, NoteEditorScreen(documentId: state.pathParameters['id']!)),
    ),
  ],
);

Page<void> _fade(GoRouterState state, Widget child) => CustomTransitionPage(
  key: state.pageKey,
  child: child,
  transitionDuration: const Duration(milliseconds: 180),
  reverseTransitionDuration: const Duration(milliseconds: 140),
  transitionsBuilder: (context, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
    child: child,
  ),
);
