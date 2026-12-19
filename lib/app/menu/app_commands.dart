import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/drawing/tools/tool_settings.dart';

/// Every action the menu bar can trigger. Screens bind the ones they support
/// with a [CommandScope]; anything unbound shows as disabled.
enum AppCommand {
  // File
  newNotebook,
  newNote,
  newFolder,
  importPdf,
  close,
  save,
  exportPdf,
  print,
  exportJson,
  exportMarkdown,
  createBackup,
  restoreBackup,
  settings,
  checkForUpdates,
  // Edit
  undo,
  redo,
  selectAll,
  duplicate,
  delete,
  find,
  // Format (typed notes)
  bold,
  italic,
  underline,
  strikethrough,
  link,
  heading1,
  heading2,
  heading3,
  body,
  bulletList,
  numberedList,
  codeBlock,
  // View
  nextTab,
  previousTab,
  zoomIn,
  zoomOut,
  fitWidth,
  actualSize,
  togglePageStrip,
  // Page
  previousPage,
  nextPage,
  insertPage,
  duplicatePage,
  deletePage,
  insertImage,
  insertPdf,
  insertImagePages,
  insertPagesFromDocument,
  movePages,
  paste,
  goToPage,
  toggleRuler,
  recordAudio,
  pauseRecording,
  versionHistory,
  bookmarkPage,
  copy,
  cut,
  // Tools
  toolPen,
  toolPencil,
  toolHighlighter,
  toolEraser,
  toolSelect,
  toolLasso,
  toolShape,
  toolText,
  toolLaser;

  static AppCommand forTool(ToolKind tool) => switch (tool) {
    ToolKind.pen => toolPen,
    ToolKind.pencil => toolPencil,
    ToolKind.highlighter => toolHighlighter,
    ToolKind.eraser => toolEraser,
    ToolKind.select => toolSelect,
    ToolKind.lasso => toolLasso,
    ToolKind.shape => toolShape,
    ToolKind.text => toolText,
    ToolKind.laser => toolLaser,
  };
}

/// Handlers for [AppCommand]s, contributed by the screens that are mounted.
/// A scope registered later (a screen pushed on top) wins over earlier ones;
/// commands it does not bind fall through to the screens beneath it, so
/// "New Notebook" still works while a document is open.
class CommandRegistry extends ChangeNotifier {
  final _scopes = LinkedHashMap<Object, Map<AppCommand, VoidCallback>>.identity();
  Set<AppCommand> _available = const {};
  bool _notifyScheduled = false;
  bool _disposed = false;

  /// Adds or replaces the handlers of [owner]. Cheap to call on every build:
  /// listeners only hear about it when the set of available commands changes.
  void register(Object owner, Map<AppCommand, VoidCallback> handlers) {
    _scopes[owner] = handlers;
    _changed();
  }

  void unregister(Object owner) {
    if (_scopes.remove(owner) != null) _changed();
  }

  VoidCallback? handlerFor(AppCommand command) {
    for (final scope in _scopes.values.toList().reversed) {
      final handler = scope[command];
      if (handler != null) return handler;
    }
    return null;
  }

  bool isAvailable(AppCommand command) => _available.contains(command);

  /// Runs the current handler of [command]; false when nothing handles it.
  bool invoke(AppCommand command) {
    final handler = handlerFor(command);
    if (handler == null) return false;
    handler();
    return true;
  }

  void _changed() {
    final available = {for (final scope in _scopes.values) ...scope.keys};
    if (setEquals(available, _available)) return;
    _available = available;
    // Registration happens during build; tell listeners once the frame is done.
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final commandRegistryProvider = Provider((ref) {
  final registry = CommandRegistry();
  ref.onDispose(registry.dispose);
  return registry;
});

/// Binds [commands] to the menu bar while this widget is mounted.
class CommandScope extends ConsumerStatefulWidget {
  const CommandScope({super.key, required this.commands, required this.child});

  final Map<AppCommand, VoidCallback> commands;
  final Widget child;

  @override
  ConsumerState<CommandScope> createState() => _CommandScopeState();
}

class _CommandScopeState extends ConsumerState<CommandScope> {
  late final CommandRegistry _registry;

  @override
  void initState() {
    super.initState();
    _registry = ref.read(commandRegistryProvider)..register(this, widget.commands);
  }

  @override
  void didUpdateWidget(CommandScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _registry.register(this, widget.commands);
  }

  @override
  void dispose() {
    _registry.unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
