import 'package:flutter/foundation.dart';

import '../../core/models/document_kind.dart';

/// A document open in a tab.
@immutable
class DocumentTab {
  const DocumentTab(this.id, this.kind, {this.page = 0});
  final String id;
  final DocumentKind kind;

  /// The page last shown, so switching back lands where the user was.
  final int page;

  String get route => kind == DocumentKind.note ? '/note/$id' : '/notebook/$id';

  DocumentTab withPage(int page) => DocumentTab(id, kind, page: page);

  Map<String, Object?> toJson() => {'id': id, 'kind': kind.name, if (page > 0) 'page': page};

  static DocumentTab? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], kind = json['kind'], page = json['page'];
    if (id is! String) return null;
    final k = DocumentKind.values.where((v) => v.name == kind).firstOrNull;
    if (k == null) return null;
    return DocumentTab(id, k, page: page is int && page > 0 ? page : 0);
  }

  @override
  bool operator ==(Object other) => other is DocumentTab && other.id == id && other.kind == kind && other.page == page;

  @override
  int get hashCode => Object.hash(id, kind, page);
}

/// The documents open in tabs, in order, and which one is in front.
/// Documents stay in their tab while the library is shown.
class OpenTabs extends ChangeNotifier {
  static const maxTabs = 20;

  final _tabs = <DocumentTab>[];
  String? _active;

  List<DocumentTab> get tabs => List.unmodifiable(_tabs);
  String? get activeId => _active;
  DocumentTab? tab(String id) => _tabs.where((t) => t.id == id).firstOrNull;

  /// Opens [id] in a tab (just after the one in front) and brings it forward.
  void open(String id, DocumentKind kind) {
    if (_active == id && tab(id) != null) return;
    if (tab(id) == null) {
      final at = _active == null ? _tabs.length : _tabs.indexWhere((t) => t.id == _active) + 1;
      _tabs.insert(at.clamp(0, _tabs.length), DocumentTab(id, kind));
      // Too many: the oldest tab that is not in front goes.
      while (_tabs.length > maxTabs) {
        _tabs.removeAt(_tabs.indexWhere((t) => t.id != id));
      }
    }
    _active = id;
    notifyListeners();
  }

  /// Closes [id]'s tab. Returns the tab to show instead: the one after it,
  /// or else the one before, or null when none are left.
  DocumentTab? close(String id) {
    final i = _tabs.indexWhere((t) => t.id == id);
    if (i < 0) return _tabs.where((t) => t.id == _active).firstOrNull;
    _tabs.removeAt(i);
    final next = _tabs.isEmpty ? null : _tabs[i.clamp(0, _tabs.length - 1)];
    if (_active == id) _active = next?.id;
    notifyListeners();
    return next;
  }

  /// Takes tabs out whose documents are gone (deleted or in the trash).
  void removeMissing(Set<String> existing) {
    final before = _tabs.length;
    _tabs.removeWhere((t) => !existing.contains(t.id));
    if (_tabs.length == before) return;
    if (_active != null && tab(_active!) == null) _active = null;
    notifyListeners();
  }

  /// The tab [offset] places from the one in front, wrapping around.
  DocumentTab? neighbour(int offset) {
    if (_tabs.length < 2 || _active == null) return null;
    final i = _tabs.indexWhere((t) => t.id == _active);
    return _tabs[(i + offset) % _tabs.length];
  }

  void rememberPage(String id, int page) {
    final i = _tabs.indexWhere((t) => t.id == id);
    if (i < 0 || _tabs[i].page == page) return;
    _tabs[i] = _tabs[i].withPage(page);
    notifyListeners();
  }

  void reorder(int from, int to) {
    if (from < 0 || from >= _tabs.length) return;
    final t = _tabs.removeAt(from);
    _tabs.insert(to.clamp(0, _tabs.length), t);
    notifyListeners();
  }

  Map<String, Object?> toJson() => {
    'tabs': [for (final t in _tabs) t.toJson()],
  };

  /// Puts back saved tabs (none in front: the app starts in the library).
  void restore(Map<String, Object?> json) {
    final list = json['tabs'];
    if (list is! List) return;
    final seen = <String>{};
    _tabs
      ..clear()
      ..addAll([
        for (final raw in list.take(maxTabs))
          if (DocumentTab.fromJson(raw) case final t? when seen.add(t.id)) t,
      ]);
    _active = null;
    notifyListeners();
  }
}
