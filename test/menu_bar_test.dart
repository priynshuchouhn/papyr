import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/services/handwriting_recognizer.dart';
import 'package:papyr/app/app.dart';
import 'package:papyr/app/menu/app_commands.dart';
import 'package:papyr/app/providers.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/window_service.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';

void main() {
  group('CommandRegistry', () {
    test('later scopes win and unbound commands fall through', () async {
      final r = CommandRegistry();
      final calls = <String>[];
      final shell = Object(), editor = Object();
      r.register(shell, {AppCommand.newNotebook: () => calls.add('shell new'), AppCommand.undo: () => calls.add('x')});
      r.register(editor, {AppCommand.undo: () => calls.add('editor undo')});
      expect(r.invoke(AppCommand.undo), isTrue);
      expect(r.invoke(AppCommand.newNotebook), isTrue);
      expect(r.invoke(AppCommand.zoomIn), isFalse);
      expect(calls, ['editor undo', 'shell new']);

      r.unregister(editor);
      await Future<void>.delayed(Duration.zero);
      r.invoke(AppCommand.undo);
      expect(calls.last, 'x');
      r.dispose();
    });

    test('notifies only when the available set changes', () async {
      final r = CommandRegistry();
      var notified = 0;
      r.addListener(() => notified++);
      final owner = Object();
      r.register(owner, {AppCommand.save: () {}});
      r.register(owner, {AppCommand.save: () {}}); // same keys, new closure
      await Future<void>.delayed(Duration.zero);
      expect(notified, 1);
      expect(r.isAvailable(AppCommand.save), isTrue);
      r.register(owner, {});
      await Future<void>.delayed(Duration.zero);
      expect(notified, 2);
      expect(r.isAvailable(AppCommand.save), isFalse);
      r.dispose();
    });
  });

  group('macOS menu bar', () {
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    Map<String, Object?>? lastMenus;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('papyr_menu_test');
      final paths = AppPaths(tmp);
      await paths.ensureCreated();
      db = AppDatabase.inMemory();
      container = ProviderContainer(
        overrides: [
          welcomeOnFirstRunProvider.overrideWithValue(false),
          appPathsProvider.overrideWithValue(paths),
          databaseProvider.overrideWithValue(db),
          handwritingRecognizerProvider.overrideWithValue(const NoHandwritingRecognizer()),
          windowServiceProvider.overrideWithValue(const NativeTitleBarWindowService()),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> pumpApp(WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.menu, (call) async {
        if (call.method == 'Menu.setMenus') lastMenus = (call.arguments as Map).cast<String, Object?>();
        return null;
      });
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const PapyrApp()));
      await settle(tester);
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.menu, null);
      debugDefaultTargetPlatformOverride = null;
    }

    /// Finds a menu item by its path of labels, e.g. ['File', 'New Note'].
    Map<String, Object?> menuItem(List<String> path) {
      var level = (lastMenus!['0']! as List).cast<Map<Object?, Object?>>();
      Map<Object?, Object?>? found;
      for (final label in path) {
        found = level.firstWhere((m) => m['label'] == label, orElse: () => throw StateError('No menu "$label"'));
        level = ((found['children'] as List?) ?? const []).cast<Map<Object?, Object?>>();
      }
      return found!.cast<String, Object?>();
    }

    Future<void> select(WidgetTester tester, List<String> path) async {
      final id = menuItem(path)['id']! as int;
      // Same path the engine uses when a menu item is clicked.
      ServicesBinding.instance.channelBuffers.push(
        SystemChannels.menu.name,
        SystemChannels.menu.codec.encodeMethodCall(MethodCall('Menu.selectedCallback', id)),
        (_) {},
      );
      await settle(tester);
    }

    testWidgets('library: file commands enabled, editor commands disabled', (tester) async {
      await pumpApp(tester);
      expect(lastMenus, isNotNull);
      expect((lastMenus!['0']! as List).map((m) => (m as Map)['label']), [
        'Papyr',
        'File',
        'Edit',
        'Format',
        'View',
        'Page',
        'Tools',
        'Window',
        'Help',
      ]);
      expect(menuItem(['Help', 'Keyboard Shortcuts'])['enabled'], isTrue);
      expect(menuItem(['File', 'New Notebook…'])['enabled'], isTrue);
      expect(menuItem(['File', 'New Notebook…'])['shortcutModifiers'], isNonZero);
      expect(menuItem(['File', 'Close'])['enabled'], isFalse);
      expect(menuItem(['View', 'Zoom In'])['enabled'], isFalse);
      expect(menuItem(['Edit', 'Undo'])['enabled'], isFalse);
      expect(menuItem(['Edit', 'Copy'])['enabled'], isFalse);

      await select(tester, ['File', 'New Note']);
      final docs = await tester.runAsync(() => container.read(libraryRepositoryProvider).allDocuments());
      expect(docs!.single.title, 'Untitled Note');
      await settle(tester);
      // The note editor is open: format commands are live.
      expect(menuItem(['Format', 'Bold'])['enabled'], isTrue);
      expect(menuItem(['File', 'Export as Markdown…'])['enabled'], isTrue);
      // The title field has focus, so clipboard items are live.
      expect(menuItem(['Edit', 'Copy'])['enabled'], isTrue);
      expect(menuItem(['Edit', 'Undo'])['enabled'], isTrue);
      await finish(tester);
    });

    testWidgets('editor: tools, view and page commands work from the menu', (tester) async {
      await tester.runAsync(
        () => container
            .read(libraryRepositoryProvider)
            .createNotebook(
              title: 'Menus',
              width: 595,
              height: 842,
              background: const PageBackground(style: PaperStyle.blank),
            ),
      );
      await pumpApp(tester);
      await tester.tap(find.text('Menus'));
      await settle(tester);

      expect(menuItem(['View', 'Zoom In'])['enabled'], isTrue);
      expect(menuItem(['File', 'New Notebook…'])['enabled'], isTrue, reason: 'falls through to the library');
      expect(menuItem(['Format', 'Bold'])['enabled'], isTrue, reason: 'bold applies to text boxes');
      expect(menuItem(['Format', 'Heading 1'])['enabled'], isFalse, reason: 'headings are for typed notes');

      await select(tester, ['Tools', 'Highlighter']);
      expect(container.read(toolSettingsProvider).tool, ToolKind.highlighter);

      await select(tester, ['Page', 'Insert Page']);
      expect(find.textContaining('/ 2'), findsOneWidget);

      await select(tester, ['File', 'Close']);
      expect(find.byType(EditableText), findsOneWidget, reason: 'only the sidebar search field is left');
      expect(menuItem(['View', 'Zoom In'])['enabled'], isFalse);
      await finish(tester);
    });
  });
}
