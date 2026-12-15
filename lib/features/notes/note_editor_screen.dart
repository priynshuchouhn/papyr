import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/menu/app_commands.dart';
import '../../app/providers.dart';
import '../library/data/library_scanner.dart';
import '../../app/theme/tokens.dart';
import '../../core/errors/app_exception.dart';
import '../../core/models/save_status.dart';
import '../../core/services/save_coordinator.dart';
import '../../shared/widgets/context_menu.dart';
import '../../shared/widgets/dialogs.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/tool_button.dart';
import '../../shared/widgets/window_drag_area.dart';
import '../export/export_flows.dart';
import '../search/search_providers.dart';
import 'markdown_controller.dart';
import 'markdown_syntax.dart';
import 'note_session.dart';
import '../tabs/document_tabs_bar.dart';
import '../versions/version_history_dialog.dart';
import '../../core/models/document_kind.dart';

/// Editor for typed (markdown) notes.
class NoteEditorScreen extends ConsumerStatefulWidget {
  const NoteEditorScreen({super.key, required this.documentId});
  final String documentId;

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen> {
  late final NoteSession _session;
  late final SaveCoordinator _saves;
  MarkdownEditingController? _body;
  late final _title = TextEditingController();
  final _titleFocus = FocusNode();
  final _bodyFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _saves = ref.read(saveCoordinatorProvider);
    _session = NoteSession(
      documentId: widget.documentId,
      store: ref.read(documentStoreProvider),
      library: ref.read(libraryRepositoryProvider),
      search: ref.read(searchRepositoryProvider),
      saves: _saves,
      versions: ref.read(versionStoreProvider),
    );
    final tabs = ref.read(openTabsProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => tabs.open(widget.documentId, DocumentKind.note));
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) _commitTitle();
    });
    _sync = ref.read(librarySyncProvider).changes.listen((r) {
      if (r.changed.contains(widget.documentId)) unawaited(_takeChangesFromElsewhere());
    });
    _session.mergedFromElsewhere.addListener(_mergedFromElsewhere);
    _session.open().then((_) {
      if (!mounted || !_session.isLoaded) return;
      _title.text = _session.title;
      setState(() {
        _body = MarkdownEditingController(text: _session.markdown, theme: _markdownTheme(context))
          ..addListener(() => _session.updateText(_body!.text));
      });
      (_session.markdown.isEmpty && _session.title.startsWith('Untitled') ? _titleFocus : _bodyFocus).requestFocus();
      if (_titleFocus.hasFocus) _title.selection = TextSelection(baseOffset: 0, extentOffset: _title.text.length);
    });
  }

  MarkdownTheme _markdownTheme(BuildContext context) {
    final c = context.colors;
    return MarkdownTheme(text: c.textPrimary, muted: c.textTertiary, accent: c.accent, codeBackground: c.hover);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _body?.theme = _markdownTheme(context);
  }

  StreamSubscription<ScanResult>? _sync;

  /// Shows the note as another device saved it, if nothing is unsaved here.
  Future<void> _takeChangesFromElsewhere() async {
    if (!await _session.reloadFromDisk() || !mounted) return;
    final body = _body;
    if (body != null && body.text != _session.markdown) {
      final at = body.selection.baseOffset.clamp(0, _session.markdown.length);
      body.value = TextEditingValue(
        text: _session.markdown,
        selection: TextSelection.collapsed(offset: at),
      );
    }
    if (!_titleFocus.hasFocus) _title.text = _session.title;
    showMessage(context, 'Updated with changes from another device.');
  }

  void _mergedFromElsewhere() {
    if (!mounted) return;
    showMessage(context, 'This note was also changed on another device. Yours is saved; theirs is in Version History.');
  }

  @override
  void dispose() {
    unawaited(_sync?.cancel());
    _session.mergedFromElsewhere.removeListener(_mergedFromElsewhere);
    _saves.track(_session.close());
    _body?.dispose();
    _title.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Future<void> _commitTitle() async {
    try {
      await _session.rename(_title.text);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  Future<void> _versionHistory() async {
    final router = GoRouter.of(context);
    final outcome = await showVersionHistory(
      context,
      documentId: _session.documentId,
      title: _session.title,
      kind: DocumentKind.note,
      saveVersion: _session.saveVersion,
      beforeRestore: _session.close,
    );
    switch (outcome) {
      case VersionRestored():
        unawaited(router.pushReplacement('/note/${_session.documentId}'));
      case VersionCopied(:final documentId):
        unawaited(router.push('/note/$documentId'));
      case null:
    }
  }

  /// Back to the library; the note stays in its tab.
  Future<void> _close() async {
    await _save();
    if (mounted) context.pop();
  }

  Future<void> _save() async {
    if (_titleFocus.hasFocus) await _commitTitle();
    await _session.flush();
  }

  /// Closes this note's tab (⌘W): the next tab, or the library.
  Future<void> _closeTab() async {
    await _save();
    if (mounted) TabNavigation.closeCurrent(context, widget.documentId);
  }

  Future<void> _insertLink() async {
    final body = _body;
    if (body == null) return;
    final url = await showTextInputDialog(context, title: 'Insert Link', hint: 'https://', confirmLabel: 'Insert');
    if (url == null) return;
    final normalized = url.contains('://') || url.startsWith('mailto:') ? url : 'https://$url';
    body.insertLink(normalized);
    _bodyFocus.requestFocus();
  }

  /// ⌘-click (Ctrl-click) on a link opens it.
  void _maybeOpenLink() {
    final keys = HardwareKeyboard.instance;
    final body = _body;
    if (body == null || !(keys.isMetaPressed || keys.isControlPressed)) return;
    final url = body.linkAt(body.selection.baseOffset);
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri != null) unawaited(ref.read(externalOpenerProvider).openUrl(uri));
  }

  void _run(void Function(MarkdownEditingController) command) {
    final body = _body;
    if (body == null) return;
    command(body);
    _bodyFocus.requestFocus();
  }

  Future<void> _export(Future<void> Function(String id) run) async {
    await _session.flush();
    await run(widget.documentId);
  }

  Future<void> _find() async {
    final search = ref.read(searchFocusProvider);
    await _close();
    search.requestFocus();
  }

  /// Menu bar commands. Undo, cut, copy and paste go to the focused text
  /// field through the menu bar itself.
  Map<AppCommand, VoidCallback> _commands() {
    final export = ExportFlows(context, ref);
    return {
      AppCommand.close: _closeTab,
      AppCommand.nextTab: () => TabNavigation.cycle(context, 1),
      AppCommand.previousTab: () => TabNavigation.cycle(context, -1),
      AppCommand.versionHistory: _versionHistory,
      AppCommand.find: _find,
      if (_body != null) ...{
        AppCommand.save: () => unawaited(_session.flush()),
        AppCommand.exportPdf: () => _export(export.exportPdf),
        AppCommand.print: () => _export(export.print),
        AppCommand.exportMarkdown: () => _export(export.exportMarkdown),
        AppCommand.exportJson: () => _export(export.exportJson),
        AppCommand.bold: () => _run((b) => b.toggleWrap('**')),
        AppCommand.italic: () => _run((b) => b.toggleWrap('*')),
        AppCommand.link: _insertLink,
        AppCommand.heading1: () => _run((b) => b.setLineKind(LineKind.heading1)),
        AppCommand.heading2: () => _run((b) => b.setLineKind(LineKind.heading2)),
        AppCommand.heading3: () => _run((b) => b.setLineKind(LineKind.heading3)),
        AppCommand.body: () => _run((b) => b.setLineKind(LineKind.paragraph)),
        AppCommand.bulletList: () => _run((b) => b.setLineKind(LineKind.bullet)),
        AppCommand.numberedList: () => _run((b) => b.setLineKind(LineKind.numbered)),
        AppCommand.codeBlock: () => _run((b) => b.insertCodeBlock()),
      },
    };
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(Map<AppCommand, VoidCallback> c) {
    final s = ref.read(platformShortcutsProvider);
    return {
      // Ctrl-Tab cycles tabs on every platform, as in browsers.
      const SingleActivator(LogicalKeyboardKey.tab, control: true): () => TabNavigation.cycle(context, 1),
      const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => TabNavigation.cycle(context, -1),
      s.primary(LogicalKeyboardKey.keyB): ?c[AppCommand.bold],
      s.primary(LogicalKeyboardKey.keyI): ?c[AppCommand.italic],
      s.primary(LogicalKeyboardKey.keyK): ?c[AppCommand.link],
      s.primary(LogicalKeyboardKey.digit1, alt: true): ?c[AppCommand.heading1],
      s.primary(LogicalKeyboardKey.digit2, alt: true): ?c[AppCommand.heading2],
      s.primary(LogicalKeyboardKey.digit3, alt: true): ?c[AppCommand.heading3],
      s.primary(LogicalKeyboardKey.digit0, alt: true): ?c[AppCommand.body],
      s.primary(LogicalKeyboardKey.digit8, shift: true): ?c[AppCommand.bulletList],
      s.primary(LogicalKeyboardKey.digit7, shift: true): ?c[AppCommand.numberedList],
      s.primary(LogicalKeyboardKey.keyS): ?c[AppCommand.save],
      s.primary(LogicalKeyboardKey.keyE): ?c[AppCommand.exportPdf],
      s.primary(LogicalKeyboardKey.keyP): ?c[AppCommand.print],
      s.primary(LogicalKeyboardKey.keyW): c[AppCommand.close]!,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final window = ref.watch(windowServiceProvider);
    final shortcuts = ref.watch(platformShortcutsProvider);
    final body = _body;

    Widget content;
    if (_session.loadError != null) {
      content = EmptyState(
        icon: Icons.error_outline,
        title: 'This note could not be opened',
        message: userMessageFor(_session.loadError!),
      );
    } else if (body == null) {
      content = const Center(child: CircularProgressIndicator(strokeWidth: 2));
    } else {
      content = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(40, 36, 40, 120),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _title,
                  focusNode: _titleFocus,
                  style: context.text.displaySmall,
                  decoration: const InputDecoration(
                    hintText: 'Title',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  onSubmitted: (_) => _bodyFocus.requestFocus(),
                ),
                const SizedBox(height: 18),
                Listener(
                  onPointerUp: (_) => WidgetsBinding.instance.addPostFrameCallback((_) => _maybeOpenLink()),
                  child: TextField(
                    controller: body,
                    focusNode: _bodyFocus,
                    maxLines: null,
                    minLines: 12,
                    keyboardType: TextInputType.multiline,
                    style: context.text.bodyLarge?.copyWith(fontSize: 15, height: 1.6),
                    cursorColor: c.accent,
                    decoration: const InputDecoration(
                      hintText: 'Start writing… Use # for headings, - for lists, ``` for code.',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final commands = _commands();
    return Scaffold(
      backgroundColor: c.workspace,
      body: CommandScope(
        commands: commands,
        child: CallbackShortcuts(
          bindings: _shortcuts(commands),
          child: Column(
            children: [
              WindowDragArea(
                child: Container(
                  height: window.topBarHeight,
                  padding: EdgeInsets.only(left: window.titleBarInsets.left + 4, right: 10),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.border)),
                  ),
                  child: Row(
                    children: [
                      ToolButton(icon: Icons.arrow_back_ios_new, iconSize: 15, tooltip: 'Library', onPressed: _close),
                      const SizedBox(width: 10),
                      ValueListenableBuilder(
                        valueListenable: _session.saveStatus,
                        builder: (context, s, _) => Text(
                          switch (s) {
                            SaveStatus.saved => 'Saved',
                            SaveStatus.pending || SaveStatus.saving => 'Saving…',
                            SaveStatus.failed => 'Not saved — retrying',
                          },
                          style: context.text.bodySmall?.copyWith(
                            color: s == SaveStatus.failed ? c.danger : c.textTertiary,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (body != null) ..._formatBar(context, shortcuts.label),
                      Container(
                        width: 1,
                        height: 20,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        color: c.border,
                      ),
                      MoreMenuButton(
                        icon: Icons.ios_share,
                        tooltip: 'Export',
                        entries: () {
                          final export = ExportFlows(context, ref);
                          Future<void> run(Future<void> Function(String) f) async {
                            await _session.flush();
                            await f(widget.documentId);
                          }

                          return [
                            MenuEntry(
                              'Export as PDF…',
                              icon: Icons.picture_as_pdf_outlined,
                              onSelected: () => run(export.exportPdf),
                            ),
                            MenuEntry('Print…', icon: Icons.print_outlined, onSelected: () => run(export.print)),
                            MenuEntry(
                              'Export as Markdown…',
                              icon: Icons.notes,
                              onSelected: () => run(export.exportMarkdown),
                            ),
                            MenuEntry(
                              'Export as JSON…',
                              icon: Icons.data_object,
                              onSelected: () => run(export.exportJson),
                            ),
                          ];
                        },
                      ),
                    ],
                  ),
                ),
              ),
              DocumentTabsBar(currentId: widget.documentId, onLeave: _save),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _formatBar(BuildContext context, String Function(String, {bool shift, bool alt}) label) {
    return [
      MenuAnchor(
        menuChildren: buildMenuItems(context, [
          MenuEntry(
            'Heading 1',
            shortcut: label('1', alt: true),
            onSelected: () => _run((b) => b.setLineKind(LineKind.heading1)),
          ),
          MenuEntry(
            'Heading 2',
            shortcut: label('2', alt: true),
            onSelected: () => _run((b) => b.setLineKind(LineKind.heading2)),
          ),
          MenuEntry(
            'Heading 3',
            shortcut: label('3', alt: true),
            onSelected: () => _run((b) => b.setLineKind(LineKind.heading3)),
          ),
          MenuEntry(
            'Body',
            shortcut: label('0', alt: true),
            onSelected: () => _run((b) => b.setLineKind(LineKind.paragraph)),
          ),
        ]),
        builder: (context, controller, _) => ToolButton(
          icon: Icons.title,
          tooltip: 'Text style',
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
      ToolButton(
        icon: Icons.format_bold,
        tooltip: 'Bold (${label('B')})',
        onPressed: () => _run((b) => b.toggleWrap('**')),
      ),
      ToolButton(
        icon: Icons.format_italic,
        tooltip: 'Italic (${label('I')})',
        onPressed: () => _run((b) => b.toggleWrap('*')),
      ),
      ToolButton(
        icon: Icons.format_list_bulleted,
        tooltip: 'Bulleted list (${label('8', shift: true)})',
        onPressed: () => _run((b) => b.setLineKind(LineKind.bullet)),
      ),
      ToolButton(
        icon: Icons.format_list_numbered,
        tooltip: 'Numbered list (${label('7', shift: true)})',
        onPressed: () => _run((b) => b.setLineKind(LineKind.numbered)),
      ),
      ToolButton(icon: Icons.code, tooltip: 'Inline code', onPressed: () => _run((b) => b.toggleWrap('`'))),
      ToolButton(icon: Icons.data_array, tooltip: 'Code block', onPressed: () => _run((b) => b.insertCodeBlock())),
      ToolButton(icon: Icons.link, tooltip: 'Link (${label('K')}) — ${label('click')} to open', onPressed: _insertLink),
    ];
  }
}
