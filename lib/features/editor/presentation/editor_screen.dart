import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/audio_controller.dart';
import '../../audio/audio_controls.dart';
import '../../../app/menu/app_commands.dart';
import '../../../app/providers.dart';
import '../../library/data/library_scanner.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/services/clipboard_service.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/models/save_status.dart';
import '../../../core/services/save_coordinator.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../../shared/widgets/dialogs.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/paper_picker.dart';
import '../../../shared/widgets/tool_button.dart';
import '../../../shared/widgets/window_drag_area.dart';
import '../../drawing/model/page_item.dart';
import '../../drawing/model/stroke.dart';
import '../../drawing/tools/tool_settings.dart';
import '../../export/export_flows.dart';
import '../../search/search_providers.dart';
import '../application/notebook_session.dart';
import '../application/viewport_controller.dart';
import 'editor_viewport.dart';
import 'page_navigator.dart';
import 'page_transfer_dialog.dart';
import '../../tabs/document_tabs_bar.dart';
import '../../tabs/open_tabs.dart';
import 'toolbar/editor_toolbar.dart';
import 'toolbar/selection_bar.dart';
import 'toolbar/toolbar_layout.dart';
import '../../versions/version_history_dialog.dart';
import '../../../core/models/document_kind.dart';

/// Editor for handwritten notebooks and annotated PDFs.
class NotebookEditorScreen extends ConsumerStatefulWidget {
  const NotebookEditorScreen({super.key, required this.documentId});
  final String documentId;

  @override
  ConsumerState<NotebookEditorScreen> createState() => _NotebookEditorScreenState();
}

class _NotebookEditorScreenState extends ConsumerState<NotebookEditorScreen> {
  late final NotebookSession _session;
  late final SaveCoordinator _saves;
  final _viewport = ViewportController();
  final _rootFocus = FocusNode(debugLabel: 'editor');
  final _canvasFocus = FocusNode(debugLabel: 'canvas');
  bool _showPages = true;
  late final AudioController _audio;

  @override
  void initState() {
    super.initState();
    _saves = ref.read(saveCoordinatorProvider);
    _session = NotebookSession(
      documentId: widget.documentId,
      store: ref.read(documentStoreProvider),
      library: ref.read(libraryRepositoryProvider),
      saves: _saves,
      tools: ref.read(toolSettingsProvider),
      handwriting: ref.read(handwritingIndexerProvider),
      versions: ref.read(versionStoreProvider),
    );
    _audio = AudioController(_session, ref.read(audioServiceProvider));
    _session.drawing.audioClock = _audio.stampNow;
    _tabs = ref.read(openTabsProvider);
    // After this frame: other widgets may be listening to the tabs.
    WidgetsBinding.instance.addPostFrameCallback((_) => _tabs.open(widget.documentId, DocumentKind.notebook));
    final page = _tabs.tab(widget.documentId)?.page ?? 0;
    _sync = ref.read(librarySyncProvider).changes.listen((r) {
      if (r.changed.contains(widget.documentId)) unawaited(_takeChangesFromElsewhere());
    });
    _session.mergedFromElsewhere.addListener(_mergedFromElsewhere);
    _pencil = ref.read(pencilTapsProvider).listen(_session.drawing.settings.pencilTap);
    _session.open().then((_) {
      if (!mounted) return;
      _canvasFocus.requestFocus();
      // Back where the user was when they last left this tab.
      if (page > 0 && _session.isOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _viewport.goToPage(page.clamp(0, _session.pages.length - 1));
        });
      }
    });
  }

  late final OpenTabs _tabs;
  StreamSubscription<ScanResult>? _sync;
  StreamSubscription<String>? _pencil;

  /// Shows the notebook as another device saved it, if nothing is unsaved here.
  Future<void> _takeChangesFromElsewhere() async {
    if (await _session.reloadFromDisk() && mounted) {
      showMessage(context, 'Updated with changes from another device.');
    }
  }

  void _mergedFromElsewhere() {
    if (!mounted) return;
    showMessage(
      context,
      'This notebook was also changed on another device. Both are kept; '
      'where you both changed a page, theirs is in Version History.',
    );
  }

  @override
  void dispose() {
    unawaited(_sync?.cancel());
    unawaited(_pencil?.cancel());
    _session.mergedFromElsewhere.removeListener(_mergedFromElsewhere);
    // close() flushes pending ink; the SaveCoordinator keeps track of it.
    if (_session.isOpen) {
      final page = _viewport.currentPage, tabs = _tabs, id = widget.documentId;
      // Not while the widget tree is being torn down.
      scheduleMicrotask(() => tabs.rememberPage(id, page));
    }
    // A recording running is kept, then the notebook is closed.
    final session = _session, audio = _audio;
    _saves.track(() async {
      await audio.shutDown().catchError((Object _) {});
      audio.dispose();
      await session.close();
    }());
    _viewport.dispose();
    _rootFocus.dispose();
    _canvasFocus.dispose();
    super.dispose();
  }

  /// Back to the library; the document stays in its tab.
  Future<void> _close() async {
    await _session.flush();
    if (mounted) context.pop();
  }

  /// Closes this document's tab (⌘W): the next tab, or the library.
  Future<void> _closeTab() async {
    await _session.flush();
    if (mounted) TabNavigation.closeCurrent(context, widget.documentId);
  }

  Future<void> _deletePage(int index) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete page ${index + 1}?',
      message: 'The page and its handwriting will be removed.',
      confirmLabel: 'Delete Page',
      destructive: true,
    );
    if (!ok) return;
    try {
      _session.deletePage(index);
    } on AppException catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _insertPage() {
    final at = _viewport.currentPage;
    _session.insertPage(afterIndex: at);
    WidgetsBinding.instance.addPostFrameCallback((_) => _viewport.goToPage(at + 1));
  }

  int get _currentIndex => _viewport.currentPage.clamp(0, _session.pages.length - 1);

  /// Pastes images (or, failing that, text as a text box) from the
  /// clipboard where the mouse is over a page, else on the current page.
  Future<void> _paste() async {
    final system = ref.read(clipboardServiceProvider);
    final own = ref.read(inkClipboardProvider);
    final hover = _session.drawing.lastHover;
    final hoverIndex = hover == null ? -1 : _session.indexOfPage(hover.pageId);
    final index = hoverIndex >= 0 ? hoverIndex : _currentIndex;
    final at = hoverIndex >= 0 ? hover!.pos : null;
    // Our own copy, unless something newer was copied since (in any app).
    if (own.clip case final clip? when own.changeCount == null || own.changeCount == await system.changeCount()) {
      try {
        await _session.pasteClip(clip, pageIndex: index, at: at);
      } catch (e, st) {
        if (mounted) showError(context, e, st);
      }
      return;
    }
    final content = await system.read();
    if (!mounted || content == null) return;
    try {
      switch (content) {
        case ClipboardImages(:final images):
          await _session.insertImages(images, pageIndex: index, at: at);
        case ClipboardText(:final text):
          await _session.insertText(text, pageIndex: index, at: at);
        case ClipboardUnsupportedFiles(:final names):
          throw InvalidOperationException('Only images can be pasted onto a page (${names.join(', ')}).');
      }
    } on AppException catch (e) {
      if (mounted) showError(context, e);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  /// Copies the selection: vectors for pasting in Papyr, a picture for
  /// other apps.
  Future<bool> _copy() async {
    final copied = await _session.copySelection();
    if (copied == null) return false;
    final (clip, png) = copied;
    final system = ref.read(clipboardServiceProvider);
    if (png != null) await system.writeImage(png);
    ref.read(inkClipboardProvider)
      ..clip = clip
      ..changeCount = await system.changeCount();
    return true;
  }

  Future<void> _cut() async {
    if (await _copy()) _session.drawing.deleteSelection();
  }

  /// Places a picked image in the middle of the current page.
  Future<void> _movePages(int index) async {
    try {
      final sent = await showMovePagesDialog(context, ref, _session, pageIndex: index);
      if (sent == null || !mounted) return;
      final pages = sent.count == 1 ? '1 page' : '${sent.count} pages';
      final verb = sent.moved ? 'Moved' : 'Copied';
      showMessage(context, switch (sent) {
        PagesSentTo(:final title) => '$verb $pages to “$title”.',
        PagesExtracted(:final title) => '$verb $pages to the new notebook “$title”.',
      });
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  Future<void> _insertPagesFromDocument() async {
    try {
      final at = await showInsertPagesDialog(context, ref, _session, afterIndex: _currentIndex);
      if (at != null && mounted) _viewport.goToPage(at);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  Future<void> _insertPdf() async {
    final paths = await ref
        .read(filePickerProvider)
        .pickFiles(extensions: ['pdf'], title: 'Insert PDF', multiple: false);
    if (paths.isEmpty || !mounted) return;
    try {
      final at = await runWithProgress(
        context,
        'Inserting PDF…',
        () => _session.insertPdf(File(paths.single), afterIndex: _currentIndex),
      );
      if (at != null && mounted) _viewport.goToPage(at);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  Future<void> _insertImagePages() async {
    final paths = await ref
        .read(filePickerProvider)
        .pickFiles(extensions: NotebookSession.imageExtensions, title: 'Insert Pictures as Pages');
    if (paths.isEmpty || !mounted) return;
    try {
      final at = await runWithProgress(context, 'Adding pages…', () async {
        final bytes = [for (final path in paths) await File(path).readAsBytes()];
        return _session.insertImagePages(bytes, afterIndex: _currentIndex);
      });
      if (at != null && mounted) _viewport.goToPage(at);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  Future<void> _insertImage() async {
    final paths = await ref
        .read(filePickerProvider)
        .pickFiles(extensions: NotebookSession.imageExtensions, title: 'Insert Image', multiple: false);
    if (paths.isEmpty || !mounted) return;
    try {
      await _session.insertImage(File(paths.single), pageIndex: _currentIndex);
    } on AppException catch (e) {
      if (mounted) showError(context, e);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  void _selectAll() {
    if (_session.pages.isNotEmpty) _session.drawing.selectAll(_session.pages[_currentIndex].id);
  }

  void _togglePages() => setState(() => _showPages = !_showPages);

  Future<void> _linkTextBox(String pageId, TextItem item) async {
    final pages = _session.pages;
    final current = item.link == null ? -1 : _session.indexOfPage(item.link!);
    final answer = await showTextInputDialog(
      context,
      title: 'Link to Page',
      initial: current >= 0 ? '${current + 1}' : '',
      hint: 'Page number, 1–${pages.length}',
      confirmLabel: 'Link',
    );
    final n = int.tryParse(answer?.trim() ?? '');
    if (n == null || !mounted) return;
    final target = _session.pages[(n - 1).clamp(0, _session.pages.length - 1)].id;
    _session.drawing.setLink(pageId, item.id, target);
  }

  Future<void> _versionHistory() async {
    final router = GoRouter.of(context);
    final outcome = await showVersionHistory(
      context,
      documentId: _session.documentId,
      title: _session.title,
      kind: DocumentKind.notebook,
      saveVersion: _session.saveVersion,
      beforeRestore: _session.close,
    );
    switch (outcome) {
      case VersionRestored():
        unawaited(router.pushReplacement('/notebook/${_session.documentId}'));
      case VersionCopied(:final documentId):
        unawaited(router.push('/notebook/$documentId'));
      case null:
    }
  }

  Future<void> _restoreProportions(ImageItem image) async {
    try {
      final bytes = await _session.assetFile(image.asset).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = Size(descriptor.width.toDouble(), descriptor.height.toDouble());
      descriptor.dispose();
      buffer.dispose();
      if (!mounted || size.isEmpty) return;
      _session.drawing.restoreImageProportions(size);
    } catch (e) {
      if (mounted) showMessage(context, 'This image could not be read.');
    }
  }

  Future<void> _playFrom(AudioStamp stamp) async {
    try {
      final found = await _audio.playFrom(stamp);
      if (!found && mounted) showMessage(context, 'The recording for this ink was deleted.');
    } on AppException catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _toggleRuler() {
    final spec = _session.pages[_currentIndex];
    _session.drawing.toggleRuler(spec.id, Size(spec.width, spec.height));
  }

  Future<void> _goToPage() async {
    final count = _session.pages.length;
    final answer = await showTextInputDialog(
      context,
      title: 'Go to Page',
      initial: '${_currentIndex + 1}',
      hint: '1–$count',
      confirmLabel: 'Go',
    );
    final n = int.tryParse(answer?.trim() ?? '');
    if (n != null && mounted) _viewport.goToPage((n - 1).clamp(0, count - 1));
  }

  Future<void> _export(Future<void> Function(String id) run) async {
    await _session.flush();
    await run(widget.documentId);
  }

  Future<void> _duplicateCurrentPage() async {
    final at = _currentIndex;
    await _session.duplicatePage(at);
    WidgetsBinding.instance.addPostFrameCallback((_) => _viewport.goToPage(at + 1));
  }

  Future<void> _find() async {
    final search = ref.read(searchFocusProvider);
    await _close();
    search.requestFocus();
  }

  /// Menu bar commands. Shortcuts below call the same functions.
  Map<AppCommand, VoidCallback> _commands() {
    if (!_session.isOpen) return {AppCommand.close: () => context.pop()};
    final d = _session.drawing;
    final export = ExportFlows(context, ref);
    return {
      AppCommand.close: _closeTab,
      AppCommand.nextTab: () => TabNavigation.cycle(context, 1),
      AppCommand.previousTab: () => TabNavigation.cycle(context, -1),
      AppCommand.save: () => unawaited(_session.flush()),
      AppCommand.exportPdf: () =>
          _export((id) => export.exportWithOptions(id, pageCount: _session.pages.length, currentPage: _currentIndex)),
      AppCommand.print: () => _export(export.print),
      AppCommand.exportJson: () => _export(export.exportJson),
      AppCommand.undo: d.undo,
      AppCommand.redo: d.redo,
      AppCommand.selectAll: _selectAll,
      AppCommand.duplicate: d.duplicateSelection,
      AppCommand.delete: d.deleteSelection,
      AppCommand.find: _find,
      AppCommand.zoomIn: _viewport.zoomIn,
      AppCommand.zoomOut: _viewport.zoomOut,
      AppCommand.fitWidth: _viewport.fitWidth,
      AppCommand.actualSize: _viewport.actualSize,
      AppCommand.togglePageStrip: _togglePages,
      AppCommand.previousPage: () => _viewport.goToPage(_viewport.currentPage - 1),
      AppCommand.nextPage: () => _viewport.goToPage(_viewport.currentPage + 1),
      AppCommand.insertPage: _insertPage,
      AppCommand.goToPage: _goToPage,
      AppCommand.toggleRuler: _toggleRuler,
      if (_audio.isAvailable) ...{
        AppCommand.recordAudio: () =>
            _audio.isRecording ? unawaited(_audio.stopRecording()) : unawaited(startRecording(context, _audio)),
        if (_audio.isRecording)
          AppCommand.pauseRecording: () =>
              unawaited(_audio.state == RecorderState.paused ? _audio.resumeRecording() : _audio.pauseRecording()),
      },
      AppCommand.bold: () => d.toggleMark(TextMark.bold),
      AppCommand.italic: () => d.toggleMark(TextMark.italic),
      AppCommand.underline: () => d.toggleMark(TextMark.underline),
      AppCommand.strikethrough: () => d.toggleMark(TextMark.strike),
      AppCommand.bulletList: () => d.toggleList(numbered: false),
      AppCommand.numberedList: () => d.toggleList(numbered: true),
      AppCommand.versionHistory: _versionHistory,
      AppCommand.bookmarkPage: () => bookmarkPage(context, _session, _currentIndex),
      AppCommand.insertImage: _insertImage,
      AppCommand.insertPdf: _insertPdf,
      AppCommand.insertImagePages: _insertImagePages,
      AppCommand.insertPagesFromDocument: _insertPagesFromDocument,
      AppCommand.movePages: () => _movePages(_currentIndex),
      AppCommand.paste: _paste,
      AppCommand.copy: _copy,
      AppCommand.cut: _cut,
      AppCommand.duplicatePage: _duplicateCurrentPage,
      AppCommand.deletePage: () => _deletePage(_currentIndex),
      for (final tool in ToolKind.values) AppCommand.forTool(tool): () => d.settings.tool = tool,
    };
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(Map<AppCommand, VoidCallback> c) {
    final s = ref.read(platformShortcutsProvider);
    return {
      // Ctrl-Tab cycles tabs on every platform, as in browsers.
      const SingleActivator(LogicalKeyboardKey.tab, control: true): () => TabNavigation.cycle(context, 1),
      const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => TabNavigation.cycle(context, -1),
      s.primary(LogicalKeyboardKey.keyZ): c[AppCommand.undo]!,
      s.primary(LogicalKeyboardKey.keyB): c[AppCommand.bold]!,
      s.primary(LogicalKeyboardKey.keyI): c[AppCommand.italic]!,
      s.primary(LogicalKeyboardKey.keyU): c[AppCommand.underline]!,
      for (final a in s.redo) a: c[AppCommand.redo]!,
      s.primary(LogicalKeyboardKey.equal): _viewport.zoomIn,
      s.primary(LogicalKeyboardKey.equal, shift: true): _viewport.zoomIn,
      s.primary(LogicalKeyboardKey.minus): _viewport.zoomOut,
      s.primary(LogicalKeyboardKey.digit0): _viewport.fitWidth,
      s.primary(LogicalKeyboardKey.digit1): _viewport.actualSize,
      s.primary(LogicalKeyboardKey.keyW): c[AppCommand.close]!,
      s.primary(LogicalKeyboardKey.keyS): c[AppCommand.save]!,
      s.primary(LogicalKeyboardKey.keyE): c[AppCommand.exportPdf]!,
      s.primary(LogicalKeyboardKey.keyP): c[AppCommand.print]!,
      s.primary(LogicalKeyboardKey.enter): _insertPage,
      s.primary(LogicalKeyboardKey.keyI, shift: true): _insertImage,
      s.primary(LogicalKeyboardKey.keyA): _selectAll,
      s.primary(LogicalKeyboardKey.keyD): c[AppCommand.duplicate]!,
      const SingleActivator(LogicalKeyboardKey.pageDown): c[AppCommand.nextPage]!,
      const SingleActivator(LogicalKeyboardKey.pageUp): c[AppCommand.previousPage]!,
      s.primary(LogicalKeyboardKey.backslash): _togglePages,
      s.primary(LogicalKeyboardKey.keyG, alt: true): _goToPage,
      s.primary(LogicalKeyboardKey.keyB, shift: true): c[AppCommand.bookmarkPage]!,
      s.primary(LogicalKeyboardKey.keyR, alt: true): ?c[AppCommand.recordAudio],
    };
  }

  /// Single-key tool shortcuts; only active while the canvas has focus so
  /// they never interfere with typing.
  KeyEventResult _onCanvasKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Keys typed into a text box on the page bubble up here; leave them.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    // Clipboard keys on the page itself; text fields keep their own.
    if ((Platform.isMacOS || Platform.isIOS ? keys.isMetaPressed : keys.isControlPressed) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed) {
      final action = switch (event.logicalKey) {
        LogicalKeyboardKey.keyV => _paste,
        LogicalKeyboardKey.keyC => _copy,
        LogicalKeyboardKey.keyX => _cut,
        _ => null,
      };
      if (action != null) {
        unawaited(action());
        return KeyEventResult.handled;
      }
    }
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) return KeyEventResult.ignored;
    final d = _session.drawing;
    if (d.cropping != null) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
          d.finishCrop();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.escape:
          d.cancelCrop();
          return KeyEventResult.handled;
        default:
          return KeyEventResult.handled; // nothing else acts on the image mid-crop
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.delete || event.logicalKey == LogicalKeyboardKey.backspace) {
      if (d.selection == null) return KeyEventResult.ignored;
      d.deleteSelection();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      d.clearSelection();
      return KeyEventResult.handled;
    }
    final char = event.character?.toUpperCase();
    if (char == 'U') {
      _toggleRuler();
      return KeyEventResult.handled;
    }
    // 1–9 pick saved pens.
    final digit = int.tryParse(char ?? '');
    final presets = d.settings.presets;
    if (digit != null && digit >= 1 && digit <= presets.length) {
      d.settings.applyPreset(presets[digit - 1]);
      return KeyEventResult.handled;
    }
    for (final tool in ToolKind.values) {
      if (tool.shortcut == char) {
        d.settings.tool = tool;
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final stylusOnly = ref.watch(preferencesProvider.select((p) => p.stylusOnlyDrawing));
    return Scaffold(
      backgroundColor: c.canvas,
      body: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          if (_session.loadError != null) {
            return CommandScope(
              commands: _commands(),
              child: Column(
                children: [
                  _TopBarFrame(onBack: () => context.pop(), child: const SizedBox()),
                  Expanded(
                    child: EmptyState(
                      icon: Icons.error_outline,
                      title: 'This document could not be opened',
                      message: userMessageFor(_session.loadError!),
                      actions: [OutlinedButton(onPressed: () => context.pop(), child: const Text('Back to Library'))],
                    ),
                  ),
                ],
              ),
            );
          }
          if (!_session.isOpen) {
            return CommandScope(
              commands: _commands(),
              child: Column(
                children: [
                  _TopBarFrame(onBack: () => context.pop(), child: const SizedBox()),
                  const Expanded(child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                ],
              ),
            );
          }
          final commands = _commands();
          return CommandScope(
            commands: commands,
            child: CallbackShortcuts(
              bindings: _shortcuts(commands),
              child: Focus(
                focusNode: _rootFocus,
                autofocus: true,
                child: Column(
                  children: [
                    _TopBarFrame(
                      onBack: _close,
                      child: _EditorTopBar(
                        session: _session,
                        viewport: _viewport,
                        showPages: _showPages,
                        onTogglePages: _togglePages,
                        onInsertPage: _insertPage,
                        onInsertImage: _insertImage,
                        audio: _audio,
                      ),
                    ),
                    DocumentTabsBar(currentId: widget.documentId, onLeave: _session.flush),
                    Expanded(
                      child: Row(
                        children: [
                          AnimatedSize(
                            duration: Motion.normal,
                            curve: Motion.curve,
                            child: _showPages
                                ? PageNavigator(
                                    session: _session,
                                    viewport: _viewport,
                                    onDeletePage: _deletePage,
                                    onMovePages: _movePages,
                                  )
                                : const SizedBox(height: double.infinity),
                          ),
                          Expanded(
                            child: ToolbarLayoutBuilder(
                              settings: _session.drawing.settings,
                              builder: (context, toolbar) => Stack(
                                children: [
                                  Positioned.fill(
                                    child: Focus(
                                      focusNode: _canvasFocus,
                                      onKeyEvent: _onCanvasKey,
                                      child: EditorViewport(
                                        session: _session,
                                        controller: _viewport,
                                        stylusOnly: stylusOnly,
                                        canvasFocus: _canvasFocus,
                                        inset: toolbar.pageInset,
                                      ),
                                    ),
                                  ),
                                  AnimatedPositioned(
                                    duration: Motion.normal,
                                    curve: Motion.curve,
                                    left: 0,
                                    right: 0,
                                    bottom: toolbar.playerBottom,
                                    child: Center(child: AudioPlayerBar(audio: _audio)),
                                  ),
                                  AnimatedPositioned(
                                    duration: Motion.normal,
                                    curve: Motion.curve,
                                    right: toolbar.pageIndicator.right,
                                    bottom: toolbar.pageIndicator.bottom,
                                    child: _PageIndicator(
                                      session: _session,
                                      viewport: _viewport,
                                      onInsertPage: _insertPage,
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: SelectionBar(
                                      drawing: _session.drawing,
                                      viewport: _viewport,
                                      pageIndexOf: _session.indexOfPage,
                                      clearArea: toolbar.clearArea,
                                      onLink: _linkTextBox,
                                      onRestoreProportions: _restoreProportions,
                                      onPlayAudio: _playFrom,
                                      onFollowLink: (id) => _viewport.goToPage(_session.indexOfPage(id)),
                                    ),
                                  ),
                                  Positioned.fill(
                                    child: EditorToolbar(
                                      drawing: _session.drawing,
                                      layout: toolbar,
                                      onToggleRuler: _toggleRuler,
                                      onInsertPage: _insertPage,
                                      reduceMotion: ref.read(windowServiceProvider).reduceMotion,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Window-draggable top bar with traffic-light inset and a back button.
class _TopBarFrame extends ConsumerWidget {
  const _TopBarFrame({required this.onBack, required this.child});
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final window = ref.watch(windowServiceProvider);
    return WindowDragArea(
      child: Container(
        height: window.topBarHeight,
        padding: EdgeInsets.only(left: window.titleBarInsets.left + 4, right: 10),
        decoration: BoxDecoration(
          color: c.workspace,
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Row(
          children: [
            ToolButton(icon: Icons.arrow_back_ios_new, iconSize: 15, tooltip: 'Library', onPressed: onBack),
            const SizedBox(width: 4),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _EditorTopBar extends ConsumerWidget {
  const _EditorTopBar({
    required this.session,
    required this.viewport,
    required this.showPages,
    required this.onTogglePages,
    required this.onInsertPage,
    required this.onInsertImage,
    required this.audio,
  });

  final AudioController audio;
  final NotebookSession session;
  final ViewportController viewport;
  final bool showPages;
  final VoidCallback onTogglePages;
  final VoidCallback onInsertPage;
  final VoidCallback onInsertImage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final shortcuts = ref.watch(platformShortcutsProvider);
    final history = session.drawing.history;
    final export = ExportFlows(context, ref);
    final current = viewport.currentPage.clamp(0, session.pages.length - 1);
    final currentIsPaper = !session.pages[current].isPdf;

    return Row(
      children: [
        ToolButton(
          icon: Icons.view_sidebar_outlined,
          tooltip: 'Page thumbnails (${shortcuts.label('\\')})',
          selected: showPages,
          onPressed: onTogglePages,
        ),
        const SizedBox(width: 8),
        Flexible(child: _EditableTitle(session: session)),
        const SizedBox(width: 10),
        _SaveIndicator(status: session.saveStatus),
        const Spacer(),
        ListenableBuilder(
          listenable: history,
          builder: (context, _) => Row(
            children: [
              ToolButton(
                icon: Icons.undo,
                tooltip: 'Undo (${shortcuts.label('Z')})',
                onPressed: history.canUndo ? session.drawing.undo : null,
              ),
              ToolButton(
                icon: Icons.redo,
                tooltip: 'Redo (${shortcuts.label('Z', shift: true)})',
                onPressed: history.canRedo ? session.drawing.redo : null,
              ),
            ],
          ),
        ),
        Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 8), color: c.border),
        ListenableBuilder(
          listenable: viewport,
          builder: (context, _) => Row(
            children: [
              ToolButton(
                icon: Icons.remove,
                tooltip: 'Zoom out (${shortcuts.label('-')})',
                onPressed: viewport.zoomOut,
              ),
              MenuAnchor(
                menuChildren: buildMenuItems(context, [
                  MenuEntry('Fit Width', shortcut: shortcuts.label('0'), onSelected: viewport.fitWidth),
                  MenuEntry('Actual Size', shortcut: shortcuts.label('1'), onSelected: viewport.actualSize),
                  const MenuEntry.divider(),
                  for (final z in const [0.5, 0.75, 1.0, 1.5, 2.0, 3.0])
                    MenuEntry('${(z * 100).round()}%', onSelected: () => viewport.setZoom(z)),
                ]),
                builder: (context, controller, _) => TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(56, 30), padding: EdgeInsets.zero),
                  onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                  child: Text(
                    '${(viewport.zoom * 100).round()}%',
                    style: context.text.labelLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
              ToolButton(icon: Icons.add, tooltip: 'Zoom in (${shortcuts.label('+')})', onPressed: viewport.zoomIn),
            ],
          ),
        ),
        Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 8), color: c.border),
        ToolButton(
          icon: Icons.note_add_outlined,
          tooltip: 'Add page (${shortcuts.label('⏎')})',
          onPressed: onInsertPage,
        ),
        ToolButton(
          icon: Icons.add_photo_alternate_outlined,
          tooltip: 'Insert image (${shortcuts.label('I', shift: true)})',
          onPressed: onInsertImage,
        ),
        AudioTopBarControls(audio: audio, recordings: session.recordings, shortcut: shortcuts.label('R', alt: true)),
        ToolButton(
          icon: Icons.texture,
          tooltip: 'Paper and templates',
          onPressed: () async {
            final page = session.pages[current];
            final choice = await showPaperDialog(
              context,
              current: page.background.style,
              pageSize: Size(page.width, page.height),
              canChangeThisPage: currentIsPaper,
            );
            if (choice == null) return;
            final (style, scope) = choice;
            session.setPaper(style, index: scope == PaperScope.thisPage ? current : null);
          },
        ),
        MenuAnchor(
          menuChildren: buildMenuItems(context, [
            MenuEntry(
              'Export…',
              icon: Icons.ios_share,
              shortcut: shortcuts.label('E'),
              onSelected: () async {
                await session.flush();
                await export.exportWithOptions(
                  session.documentId,
                  pageCount: session.pages.length,
                  currentPage: viewport.currentPage.clamp(0, session.pages.length - 1),
                );
              },
            ),
            MenuEntry(
              'Print…',
              icon: Icons.print_outlined,
              shortcut: shortcuts.label('P'),
              onSelected: () async {
                await session.flush();
                await export.print(session.documentId);
              },
            ),
            MenuEntry(
              'Export as JSON…',
              icon: Icons.data_object,
              onSelected: () async {
                await session.flush();
                await export.exportJson(session.documentId);
              },
            ),
          ]),
          builder: (context, controller, _) => ToolButton(
            icon: Icons.ios_share,
            tooltip: 'Export',
            onPressed: () => controller.isOpen ? controller.close() : controller.open(),
          ),
        ),
      ],
    );
  }
}

class _EditableTitle extends StatefulWidget {
  const _EditableTitle({required this.session});
  final NotebookSession session;

  @override
  State<_EditableTitle> createState() => _EditableTitleState();
}

class _EditableTitleState extends State<_EditableTitle> {
  late final _controller = TextEditingController(text: widget.session.title);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _commit() async {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      _controller.text = widget.session.title;
      return;
    }
    try {
      await widget.session.rename(value);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: IntrinsicWidth(
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          style: context.text.titleMedium,
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            hoverColor: c.hover,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.circular(Radii.sm)),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
          ),
          onSubmitted: (_) => _focus.unfocus(),
        ),
      ),
    );
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.status});
  final ValueListenable<SaveStatus> status;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ValueListenableBuilder(
      valueListenable: status,
      builder: (context, s, _) {
        final (label, color) = switch (s) {
          SaveStatus.saved => ('Saved', c.textTertiary),
          SaveStatus.pending || SaveStatus.saving => ('Saving…', c.textTertiary),
          SaveStatus.failed => ('Not saved — retrying', c.danger),
        };
        return Semantics(
          liveRegion: true,
          child: Text(label, style: context.text.bodySmall?.copyWith(color: color)),
        );
      },
    );
  }
}

class _PageIndicator extends StatelessWidget {
  const _PageIndicator({required this.session, required this.viewport, required this.onInsertPage});
  final NotebookSession session;
  final ViewportController viewport;
  final VoidCallback onInsertPage;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListenableBuilder(
      listenable: viewport,
      builder: (context, _) {
        final total = session.pages.length;
        final current = viewport.currentPage.clamp(0, total - 1);
        return Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: c.surfaceRaised,
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: c.border),
            boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ToolButton(
                icon: Icons.keyboard_arrow_up,
                tooltip: 'Previous page',
                size: 26,
                onPressed: current > 0 ? () => viewport.goToPage(current - 1) : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  '${current + 1} / $total',
                  style: context.text.labelLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
              ToolButton(
                icon: Icons.keyboard_arrow_down,
                tooltip: 'Next page',
                size: 26,
                onPressed: current < total - 1 ? () => viewport.goToPage(current + 1) : null,
              ),
              Container(width: 1, height: 16, color: c.border, margin: const EdgeInsets.symmetric(horizontal: 2)),
              ToolButton(icon: Icons.add, tooltip: 'Add page after this one', size: 26, onPressed: onInsertPage),
            ],
          ),
        );
      },
    );
  }
}
