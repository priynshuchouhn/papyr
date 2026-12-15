import 'package:flutter/foundation.dart';

import 'ink_edit.dart';

/// Linear undo/redo stack of [InkEdit]s.
class UndoHistory extends ChangeNotifier {
  UndoHistory({this.limit = 300});

  final int limit;
  final _undo = <InkEdit>[];
  final _redo = <InkEdit>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void push(InkEdit edit) {
    if (edit.isEmpty) return;
    _undo.add(edit);
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
    notifyListeners();
  }

  /// Pops the edit to revert, or null.
  InkEdit? popUndo() {
    if (_undo.isEmpty) return null;
    final edit = _undo.removeLast();
    _redo.add(edit);
    notifyListeners();
    return edit;
  }

  /// Pops the edit to re-apply, or null.
  InkEdit? popRedo() {
    if (_redo.isEmpty) return null;
    final edit = _redo.removeLast();
    _undo.add(edit);
    notifyListeners();
    return edit;
  }

  /// Drops history entries for a page that no longer exists.
  void forgetPage(String pageId) {
    _undo.removeWhere((e) => e.pageId == pageId);
    _redo.removeWhere((e) => e.pageId == pageId);
    notifyListeners();
  }

  void clear() {
    _undo.clear();
    _redo.clear();
    notifyListeners();
  }
}
