import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/app/menu/app_commands.dart';
import 'package:papyr/features/tabs/document_tabs_bar.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/editor/presentation/editor_viewport.dart';
import 'package:papyr/core/services/handwriting_recognizer.dart';
import 'package:papyr/core/services/clipboard_service.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/presentation/page_items_layer.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:flutter/services.dart';
import 'package:papyr/app/app.dart';
import 'package:papyr/app/providers.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/window_service.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/editor/presentation/page_canvas.dart';

class _FakeClipboard implements ClipboardService {
  ClipboardContent? next;
  int count = 0;
  Uint8List? written;
  @override
  Future<ClipboardContent?> read() async => next;
  @override
  Future<void> writeImage(Uint8List png) async {
    written = png;
    count++;
  }

  @override
  Future<int?> changeCount() async => count;
}

/// Drives the real app shell (router, sidebar, library, editor) against an
/// in-memory database and a temporary data folder.
void main() {
  late Directory tmp;
  late AppPaths paths;
  late AppDatabase db;
  late ProviderContainer container;
  late _FakeClipboard clipboard;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('papyr_widget_test');
    paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.inMemory();
    clipboard = _FakeClipboard();
    container = _container = ProviderContainer(
      overrides: [
        welcomeOnFirstRunProvider.overrideWithValue(false),
        clipboardServiceProvider.overrideWithValue(clipboard),
        handwritingRecognizerProvider.overrideWithValue(const NoHandwritingRecognizer()),
        appPathsProvider.overrideWithValue(paths),
        databaseProvider.overrideWithValue(db),
        windowServiceProvider.overrideWithValue(const NativeTitleBarWindowService()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const PapyrApp()));
    await settle(tester);
  }

  testWidgets('empty library shows the onboarding state and sidebar', (tester) async {
    await pumpApp(tester);
    expect(find.text('All Notes'), findsWidgets);
    expect(find.text('Start your first notebook'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
    expect(find.text('Trash'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('existing notebooks are listed and open in the editor', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Calculus',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.grid),
          ),
    );
    await pumpApp(tester);
    expect(find.text('Calculus'), findsOneWidget);
    expect(find.text('1 item'), findsOneWidget);

    await tester.tap(find.text('Calculus'));
    await settle(tester);
    expect(find.byTooltip('Previous page'), findsOneWidget);
    expect(find.textContaining('1 / 1'), findsOneWidget);

    // Draw one pen stroke across the page with the mouse.
    final canvas = tester.getRect(find.byType(PageCanvas).first);
    final gesture = await tester.startGesture((canvas.topCenter + const Offset(0, 200)), kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 12; i++) {
      await gesture.moveBy(const Offset(8, 3));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await gesture.up();
    await settle(tester);
    await unmount(tester);

    final store = container.read(documentStoreProvider);
    final id = (await tester.runAsync(() => container.read(libraryRepositoryProvider).allDocuments()))!.single.id;
    final manifest = (await tester.runAsync(() => store.readManifest(id)))!;
    final json = await tester.runAsync(() => store.readPageJson(id, manifest.pages.single.id));
    expect(InkCodec.decode(json), hasLength(1));
  });

  testWidgets('laser pointer shows a trail that fades and leaves no ink', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Talk',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.grid),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Talk'));
    await settle(tester);

    await tester.tap(find.byTooltip('Laser Pointer  (K)'));
    await tester.pump();
    await tester.tap(find.byTooltip('Laser Pointer  (K)'));
    await tester.pump();
    expect(find.text('Fades away, never saved'), findsOneWidget);

    final page = tester.widget<PageCanvas>(find.byType(PageCanvas).first);
    final laser = page.session.drawing.laser;
    final canvas = tester.getRect(find.byType(PageCanvas).first);
    final gesture = await tester.startGesture((canvas.topCenter + const Offset(0, 200)), kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 12; i++) {
      await gesture.moveBy(const Offset(8, 3));
      await tester.pump(const Duration(milliseconds: 8));
    }
    expect(laser.strokes.single.points.length, greaterThan(5));
    await gesture.up();
    await tester.pump();
    expect(laser.isVisible, isTrue);

    // The trail runs on wall-clock time; let it expire, then draw frames.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(laser.isVisible, isFalse);
    expect(page.session.drawing.history.canUndo, isFalse);
    await unmount(tester);

    final store = container.read(documentStoreProvider);
    final id = (await tester.runAsync(() => container.read(libraryRepositoryProvider).allDocuments()))!.single.id;
    final manifest = (await tester.runAsync(() => store.readManifest(id)))!;
    final json = await tester.runAsync(() => store.readPageJson(id, manifest.pages.single.id));
    expect(InkCodec.decode(json), isEmpty);
  });

  testWidgets('first launch shows the welcome tour once; its New Notebook button opens the dialog', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ProviderContainer fresh() => ProviderContainer(
      overrides: [
        handwritingRecognizerProvider.overrideWithValue(const NoHandwritingRecognizer()),
        appPathsProvider.overrideWithValue(paths),
        databaseProvider.overrideWithValue(db),
        windowServiceProvider.overrideWithValue(const NativeTitleBarWindowService()),
      ],
    );
    final first = fresh();
    addTearDown(first.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: first, child: const PapyrApp()));
    await settle(tester);
    expect(find.text('Welcome to Papyr'), findsOneWidget);
    for (final title in ['Write the way you think', 'Bring everything in', 'Find it, keep it']) {
      await tester.tap(find.text('Next'));
      await settle(tester);
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('New Notebook')));
    await settle(tester);
    expect(find.text('PAPER'), findsOneWidget, reason: 'the New Notebook dialog');
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    await unmount(tester);

    final second = fresh();
    addTearDown(second.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: second, child: const PapyrApp()));
    await settle(tester);
    expect(find.text('Welcome to Papyr'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Help: topics, searching them, and the shortcut list', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Help'));
    await settle(tester);
    expect(find.text('Papyr Help'), findsOneWidget);
    expect(find.text('Getting started'), findsWidgets);

    await tester.enterText(find.widgetWithText(TextField, 'Search help'), 'microphone');
    await settle(tester);
    expect(find.text('Recording audio'), findsWidgets);
    expect(find.text('Writing and drawing'), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, 'Search help'), 'laser');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Keyboard shortcuts'));
    await settle(tester);
    final s = container.read(platformShortcutsProvider);
    expect(find.text('Laser pointer'), findsOneWidget);
    expect(find.text(s.label('N')), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(find.text('Papyr Help'), findsNothing);
    await unmount(tester);
  });

  testWidgets('New Notebook dialog creates a notebook', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('New Notebook').last);
    await settle(tester);
    expect(find.text('PAPER'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Field notes');
    await tester.tap(find.text('Create'));
    await settle(tester);

    final docs = await tester.runAsync(() => container.read(libraryRepositoryProvider).allDocuments());
    expect(docs!.map((d) => d.title), ['Field notes']);
    await unmount(tester);
  });

  testWidgets('New Notebook: a template and a saved custom size', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('New Notebook').last);
    await settle(tester);
    expect(find.text('TEMPLATES'), findsOneWidget);
    await tester.tap(find.text('Cornell Notes'));
    await tester.pump();

    // Custom size, saved for next time.
    await tester.tap(find.text('A4').last);
    await settle(tester);
    await tester.tap(find.text('Custom…').last);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Width'), '150');
    await tester.enterText(find.widgetWithText(TextField, 'Height'), '200');
    await tester.enterText(find.widgetWithText(TextField, 'Save size as (optional)'), 'Pocket');
    await tester.tap(find.text('Create'));
    await settle(tester);

    final doc = (await tester.runAsync(() => container.read(libraryRepositoryProvider).allDocuments()))!.single;
    final manifest = (await tester.runAsync(() => container.read(documentStoreProvider).readManifest(doc.id)))!;
    final page = manifest.pages.single;
    expect(page.background.style, PaperStyle.cornell);
    expect(page.width, closeTo(150 * 72 / 25.4, 0.01));
    expect(page.height, closeTo(200 * 72 / 25.4, 0.01));
    expect(container.read(preferencesProvider).savedPageSizes.map((o) => o.label), ['Pocket']);
    await unmount(tester);
  });

  testWidgets('text tool: typing goes into the box, not to tool shortcuts', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Memo',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.ruled),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Memo'));
    await settle(tester);
    final session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    final drawing = session.drawing;

    await tester.tap(find.byTooltip('More tools'));
    await settle(tester);
    await tester.tap(find.byTooltip('Text  (T)'));
    await tester.pump();
    final canvas = tester.getRect(find.byType(PageCanvas).first);
    await tester.tapAt(canvas.topLeft + const Offset(80, 120), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(drawing.editing, isNotNull);
    expect(find.byType(TextField), findsWidgets);

    // Letters that are also tool shortcuts (E = eraser, P = pen, T = text).
    await tester.enterText(
      find.descendant(of: find.byType(TextBoxEditor), matching: find.byType(TextField)),
      'Pet ideas',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(drawing.settings.tool, ToolKind.text, reason: 'typing must not switch tools');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(drawing.editing, isNull);
    final page = session.pages.single.id;
    expect((session.inkFor(page)!.items.single as TextItem).text, 'Pet ideas');
    expect(
      find.descendant(of: find.byType(PageCanvas), matching: find.text('Pet ideas')),
      findsOneWidget,
      reason: 'shown on the page',
    );

    // Undo from the menu command removes it again.
    drawing.undo();
    await tester.pump();
    expect(session.inkFor(page)!.items, isEmpty);
    await unmount(tester);
  });

  testWidgets('images and text paste where the mouse is; dropped files land where dropped', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Moodboard',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.blank),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Moodboard'));
    await settle(tester);
    final canvasFinder = find.byType(PageCanvas).first;
    final session = tester.widget<PageCanvas>(canvasFinder).session;
    final page = session.pages.single.id;
    final canvas = tester.getRect(canvasFinder);
    final zoom = canvas.width / 595;
    Offset onPage(Offset local) => canvas.topLeft + local * zoom;
    List<PageItem> items() => session.inkFor(page)!.items;
    Future<void> realWait() async {
      // File reads, image decoding and the asset write run on real time.
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump();
      }
    }

    final picture = img.encodePng(img.Image(width: 120, height: 60));

    // Focus the page (select tool, click on empty paper), then hover.
    await tester.tap(find.byTooltip('More tools'));
    await settle(tester);
    await tester.tap(find.byTooltip('Select  (S)'));
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: onPage(const Offset(500, 700)));
    await mouse.down(onPage(const Offset(500, 700)));
    await mouse.up();
    await mouse.moveTo(onPage(const Offset(200, 260)));
    await tester.pump();

    clipboard.next = ClipboardImages([picture]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await realWait();
    final pasted = items().single as ImageItem;
    expect(pasted.rect.center.dx, closeTo(200, 1));
    expect(pasted.rect.center.dy, closeTo(260, 1));
    expect(pasted.rect.size, const Size(90, 45));

    clipboard.next = const ClipboardText('Colour palette ideas');
    await mouse.moveTo(onPage(const Offset(60, 330)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await realWait();
    final text = items().whereType<TextItem>().single;
    expect(text.text, 'Colour palette ideas');
    expect(text.origin.dx, closeTo(60, 1));
    await mouse.removePointer();

    // A drop, delivered the way the native plugin sends it.
    final file = File('${tmp.path}/dropped.png')..writeAsBytesSync(picture);
    Future<void> native(String method, Object args) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'desktop_drop',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
    final at = onPage(const Offset(400, 380));
    await native('entered', [at.dx, at.dy]);
    await native('updated', [at.dx, at.dy]);
    await tester.pump();
    expect(
      find.descendant(
        of: canvasFinder,
        matching: find.byWidgetPredicate((w) => w is IgnorePointer && w.child is DecoratedBox),
      ),
      findsOneWidget,
      reason: 'the page under the drag is highlighted',
    );
    await native('performOperation', [file.path]);
    await realWait();
    await realWait();
    final dropped = items().whereType<ImageItem>().where((i) => i.id != pasted.id).single;
    expect(dropped.rect.center.dx, closeTo(400, 1));
    expect(dropped.rect.center.dy, closeTo(380, 1));
    expect(
      find.descendant(
        of: canvasFinder,
        matching: find.byWidgetPredicate((w) => w is IgnorePointer && w.child is DecoratedBox),
      ),
      findsNothing,
    );
    await unmount(tester);
  });

  testWidgets('copy and paste a selection with the keyboard; a newer copy elsewhere wins', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Sketches',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.blank),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Sketches'));
    await settle(tester);
    final canvasFinder = find.byType(PageCanvas).first;
    final session = tester.widget<PageCanvas>(canvasFinder).session;
    final page = session.pages.single.id;
    final canvas = tester.getRect(canvasFinder);
    final zoom = canvas.width / 595;
    Offset onPage(Offset local) => canvas.topLeft + local * zoom;
    Future<void> realWait() async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump();
      }
    }

    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await realWait();
    }

    // Draw a stroke, select everything.
    final g = await tester.startGesture(onPage(const Offset(100, 100)), kind: PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await g.moveBy(Offset(12 * zoom, 4 * zoom));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await g.up();
    await tester.pump();
    await shortcut(LogicalKeyboardKey.keyA);
    expect(session.drawing.selection?.count, 1);

    await shortcut(LogicalKeyboardKey.keyC);
    expect(clipboard.written, isNotNull, reason: 'a picture went to the system clipboard');
    await shortcut(LogicalKeyboardKey.keyV);
    final strokes = session.inkFor(page)!.strokes;
    expect(strokes, hasLength(2));
    expect(strokes[1].bounds.topLeft - strokes[0].bounds.topLeft, const Offset(16, 16));

    await shortcut(LogicalKeyboardKey.keyX);
    expect(session.inkFor(page)!.strokes, hasLength(1), reason: 'cut removes the pasted copy');

    // Something else copied in another app: that is pasted instead.
    clipboard
      ..count += 1
      ..next = const ClipboardText('from another app');
    await shortcut(LogicalKeyboardKey.keyV);
    expect(session.inkFor(page)!.items.whereType<TextItem>().single.text, 'from another app');
    expect(session.inkFor(page)!.strokes, hasLength(1));
    await unmount(tester);
  });

  testWidgets('Go to Page, bookmarks in the sidebar, and ⌘-click on a page link', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Handbook',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.blank),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Handbook'));
    await settle(tester);
    final session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    final viewport = tester.widget<EditorViewport>(find.byType(EditorViewport)).controller;
    session
      ..insertPage(afterIndex: 0)
      ..insertPage(afterIndex: 1)
      ..setBookmark(2, 'Appendix');
    await settle(tester);

    // ⌥⌘G, type a number.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.alt);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.alt);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await settle(tester);
    expect(find.text('Go to Page'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '2');
    await tester.tap(find.text('Go'));
    await settle(tester);
    expect(viewport.currentPage, 1);

    // The bookmark list jumps to its page.
    await tester.tap(find.byTooltip('Bookmarks'));
    await settle(tester);
    await tester.tap(find.text('Appendix'));
    await settle(tester);
    expect(viewport.currentPage, 2);

    // A linked text box on page 3 sends ⌘-click to page 1.
    final last = session.pages[2].id;
    session.drawing.commit(
      InkEdit(
        pageId: last,
        addedItems: [
          TextItem(
            id: 'back',
            origin: const Offset(60, 60),
            width: 200,
            text: 'Back to start',
            link: session.pages[0].id,
          ),
        ],
      ),
    );
    await settle(tester);
    final canvas = tester.getRect(find.byWidgetPredicate((w) => w is PageCanvas && w.spec.id == last));
    final zoom = canvas.width / 595;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.tapAt(canvas.topLeft + const Offset(80, 68) * zoom);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await settle(tester);
    expect(viewport.currentPage, 0);
    expect(session.inkFor(last)!.strokes, isEmpty, reason: 'following a link draws nothing');
    await unmount(tester);
  });

  testWidgets('Version History restores an older version and reopens the notebook', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Lab book',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.blank),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Lab book'));
    await settle(tester);
    var session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    final page = session.pages.single.id;
    session.drawing.commit(
      InkEdit(
        pageId: page,
        addedItems: [TextItem(id: 'r', origin: const Offset(60, 60), width: 200, text: 'Result: 42')],
      ),
    );
    await tester.runAsync(() => session.saveVersion('Experiment 1'));
    session.drawing.commit(InkEdit(pageId: page, removedItems: [RemovedItem(0, session.inkFor(page)!.items.single)]));
    await tester.runAsync(session.flush);

    container.read(commandRegistryProvider).invoke(AppCommand.versionHistory);
    for (var i = 0; i < 6; i++) {
      await settle(tester);
    }
    expect(find.textContaining('Experiment 1'), findsOneWidget);
    final row = find.ancestor(of: find.textContaining('Experiment 1'), matching: find.byType(Row)).last;
    await tester.tap(find.descendant(of: row, matching: find.text('Restore')));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    // File work started from the dialog advances only while the test pumps.
    final before = session;
    for (var i = 0; i < 40 && identical(session, before); i++) {
      await settle(tester);
      session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    }
    await settle(tester);
    expect(session.isOpen, isTrue, reason: 'a fresh editor on the restored notebook');
    await tester.runAsync(() => session.loadInk(page));
    expect(session.inkFor(page)!.items.whereType<TextItem>().single.text, 'Result: 42');
    expect(find.text('Lab book'), findsWidgets);
    await unmount(tester);
  });

  testWidgets('mix a custom colour, save the pen, and pick it again with 1', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Sketchbook',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.blank),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Sketchbook'));
    await settle(tester);
    final tools = container.read(toolSettingsProvider);

    await tester.tap(find.byTooltip('More colours…'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('hex-field')), '0F9D8A');
    await tester.pump();
    await tester.tap(find.text('Add to My Colours'));
    await settle(tester);
    expect(tools.config(StrokeTool.pen).color, 0xFF0F9D8A);
    expect(tools.customColors, [0xFF0F9D8A]);

    await tester.tap(find.byTooltip('Pen  (P)'));
    await settle(tester);
    await tester.tap(find.byTooltip('Save Current Pen'));
    await settle(tester);
    expect(tools.presets.single.color, 0xFF0F9D8A);
    expect(find.byTooltip('Pen, 2.2 pt  (1)'), findsOneWidget);

    // Something else, then 1 on the page brings the saved pen back.
    await tester.tap(find.byTooltip('Highlighter  (H)'));
    await tester.pump();
    final canvas = tester.getRect(find.byType(PageCanvas).first);
    await tester.tapAt((canvas.topCenter + const Offset(0, 200)));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pump();
    expect(tools.tool, ToolKind.pen);
    expect(tools.config(StrokeTool.pen).color, 0xFF0F9D8A);
    await unmount(tester);
  });

  testWidgets('tabs: open two notebooks, switch between them, ⌘W closes a tab', (tester) async {
    final repo = container.read(libraryRepositoryProvider);
    for (final title in ['Physics', 'Chemistry']) {
      await tester.runAsync(
        () => repo.createNotebook(
          title: title,
          width: 595,
          height: 842,
          background: const PageBackground(style: PaperStyle.ruled),
        ),
      );
    }
    await pumpApp(tester);
    await tester.tap(find.text('Physics'));
    await settle(tester);
    expect(find.byType(DocumentTabsBar), findsOneWidget);
    expect(find.byTooltip('Close Tab'), findsNothing, reason: 'no tab bar with one document open');

    // Back to the library; Physics stays open in its tab.
    final session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    session.insertPage();
    session.insertPage();
    await settle(tester);
    await tester.tap(find.byTooltip('Library'));
    await settle(tester);
    await tester.tap(find.text('Chemistry'));
    await settle(tester);
    expect(find.byTooltip('Close Tab'), findsNWidgets(2));
    final tabs = container.read(openTabsProvider);
    expect(tabs.tabs.length, 2);

    // Switch to Physics with the tab, then back with Ctrl-Tab.
    await tester.tap(find.descendant(of: find.byType(DocumentTabsBar), matching: find.text('Physics')));
    await settle(tester);
    expect(tester.widget<PageCanvas>(find.byType(PageCanvas).first).session.title, 'Physics');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(tester.widget<PageCanvas>(find.byType(PageCanvas).first).session.title, 'Chemistry');

    // Closing Chemistry's tab shows Physics; closing that goes to the library.
    await tester.tap(find.byTooltip('Close Tab').last); // Chemistry's, the second tab
    await settle(tester);
    final left = tabs.tabs.map((t) => t.id).toList();
    expect(left, hasLength(1));
    expect(tester.widget<PageCanvas>(find.byType(PageCanvas).first).session.title, 'Physics');
    container.read(commandRegistryProvider).invoke(AppCommand.close);
    await settle(tester);
    expect(find.byType(PageCanvas), findsNothing);
    expect(tabs.tabs, isEmpty);
    await unmount(tester);
  });

  testWidgets('editor Paper dialog changes this page or all pages', (tester) async {
    await tester.runAsync(
      () => container
          .read(libraryRepositoryProvider)
          .createNotebook(
            title: 'Plans',
            width: 595,
            height: 842,
            background: const PageBackground(style: PaperStyle.ruled),
          ),
    );
    await pumpApp(tester);
    await tester.tap(find.text('Plans'));
    await settle(tester);
    final session = tester.widget<PageCanvas>(find.byType(PageCanvas).first).session;
    session.insertPage();
    await settle(tester);

    await tester.tap(find.byTooltip('Paper and templates'));
    await settle(tester);
    await tester.tap(find.text('Weekly Planner'));
    await tester.pump();
    await tester.tap(find.text('Apply to This Page'));
    await settle(tester);
    expect(session.pages.map((p) => p.background.style), [PaperStyle.weeklyPlanner, PaperStyle.ruled]);

    await tester.tap(find.byTooltip('Paper and templates'));
    await settle(tester);
    await tester.tap(find.text('Music Staff'));
    await tester.pump();
    await tester.tap(find.text('Apply to All Pages'));
    await settle(tester);
    expect(session.pages.map((p) => p.background.style), [PaperStyle.music, PaperStyle.music]);
    await unmount(tester);
  });
}

/// Pumps frames while letting real I/O (sqlite, files) complete.
/// The app under test, so [settle] can wait for its saves.
ProviderContainer? _container;

/// Lets timers, frames and real file work run, including any save (and the
/// version taken before a document's first save) that is under way.
Future<void> settle(WidgetTester tester) async {
  Future<void> step() async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 50));
  }

  for (var i = 0; i < 16; i++) {
    await step();
  }
  final saves = _container?.read(saveCoordinatorProvider);
  for (var i = 0; i < 80 && (saves?.isSaving ?? false); i++) {
    await step();
  }
}

/// Removes the app so sessions flush and stream subscriptions close before
/// the database is torn down.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await settle(tester);
}
