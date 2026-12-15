import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../history/ink_edit.dart';
import 'page_item.dart';
import 'stroke.dart';

/// The mutable content of one page: ink strokes, plus images and text
/// boxes ([items], drawn below the ink). Listeners are notified after every
/// applied edit; the version counters let renderers and autosave detect what
/// changed cheaply.
class PageInk extends ChangeNotifier {
  PageInk(this.pageId, [List<Stroke>? strokes, List<PageItem>? items]) : _strokes = strokes ?? [], _items = items ?? [];

  final String pageId;
  final List<Stroke> _strokes;
  final List<PageItem> _items;

  /// Incremented on every change.
  int version = 0;

  /// Incremented when strokes change.
  int strokesVersion = 0;

  /// Incremented when items change.
  int itemsVersion = 0;

  List<PageItem> get items => List.unmodifiable(_items);

  PageItem? itemById(String id) {
    for (final i in _items) {
      if (i.id == id) return i;
    }
    return null;
  }

  int indexOfItem(String id) => _items.indexWhere((i) => i.id == id);

  /// Topmost item under [point], optionally only of type [T].
  T? itemAt<T extends PageItem>(Offset point, {double slop = 0}) {
    for (final i in _items.reversed) {
      if (i is T && i.bounds.inflate(slop).contains(point)) return i;
    }
    return null;
  }

  /// When the last change only appended [lastAppended], renderers may extend
  /// their cache instead of rebuilding it.
  List<Stroke>? lastAppended;

  /// Page area touched by the last change (removed and added ink), or null
  /// when everything may have changed. Lets tiled renderers redraw only the
  /// tiles under an edit.
  Rect? lastChangeBounds;

  static Rect? _boundsOf(Iterable<Stroke> strokes) {
    Rect? r;
    for (final s in strokes) {
      r = r == null ? s.bounds : r.expandToInclude(s.bounds);
    }
    return r;
  }

  List<Stroke> get strokes => List.unmodifiable(_strokes);
  int get length => _strokes.length;
  bool get isEmpty => _strokes.isEmpty;

  Stroke? byId(String id) {
    for (final s in _strokes) {
      if (s.id == id) return s;
    }
    return null;
  }

  int indexOf(String id) => _strokes.indexWhere((s) => s.id == id);

  /// Iterates strokes whose bounds overlap [area].
  Iterable<Stroke> strokesIn(Rect area) => _strokes.where((s) => s.bounds.overlaps(area));

  /// Applies [edit]: removes its removed strokes, then appends its added ones.
  void apply(InkEdit edit) {
    final removedIds = {for (final r in edit.removed) r.stroke.id};
    if (removedIds.isNotEmpty) _strokes.removeWhere((s) => removedIds.contains(s.id));
    _strokes.addAll(edit.added);
    final removedItemIds = {for (final r in edit.removedItems) r.item.id};
    if (removedItemIds.isNotEmpty) _items.removeWhere((i) => removedItemIds.contains(i.id));
    _items.addAll(edit.addedItems);
    lastAppended = removedIds.isEmpty ? edit.added : null;
    lastChangeBounds = _boundsOf([for (final r in edit.removed) r.stroke, ...edit.added]) ?? Rect.zero;
    _bump(edit);
  }

  void _bump(InkEdit edit) {
    if (edit.touchesStrokes) strokesVersion++;
    if (edit.touchesItems) itemsVersion++;
    version++;
    notifyListeners();
  }

  /// Reverts [edit] exactly, restoring removed strokes at their original
  /// z-order positions.
  void revert(InkEdit edit) {
    final addedIds = {for (final s in edit.added) s.id};
    if (addedIds.isNotEmpty) _strokes.removeWhere((s) => addedIds.contains(s.id));
    final sorted = [...edit.removed]..sort((a, b) => a.index.compareTo(b.index));
    for (final r in sorted) {
      _strokes.insert(r.index.clamp(0, _strokes.length), r.stroke);
    }
    final addedItemIds = {for (final i in edit.addedItems) i.id};
    if (addedItemIds.isNotEmpty) _items.removeWhere((i) => addedItemIds.contains(i.id));
    final sortedItems = [...edit.removedItems]..sort((a, b) => a.index.compareTo(b.index));
    for (final r in sortedItems) {
      _items.insert(r.index.clamp(0, _items.length), r.item);
    }
    // Nothing was appended, but if only items changed the ink is unchanged.
    lastAppended = edit.touchesStrokes ? null : const [];
    lastChangeBounds = _boundsOf([for (final r in edit.removed) r.stroke, ...edit.added]) ?? Rect.zero;
    _bump(edit);
  }

  /// Replaces all strokes (used when loading).
  void replaceAll(List<Stroke> strokes) {
    _strokes
      ..clear()
      ..addAll(strokes);
    lastAppended = null;
    lastChangeBounds = null;
    strokesVersion++;
    version++;
    notifyListeners();
  }
}
