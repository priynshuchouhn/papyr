import 'package:flutter/foundation.dart';

import '../model/page_item.dart';
import '../model/stroke.dart';

/// A stroke removed by an edit, with its z-order index before the edit.
@immutable
class RemovedStroke {
  const RemovedStroke(this.index, this.stroke);
  final int index;
  final Stroke stroke;
}

/// An item removed by an edit, with its z-order index before the edit.
@immutable
class RemovedItem {
  const RemovedItem(this.index, this.item);
  final int index;
  final PageItem item;
}

/// The single unit of change for ink: some strokes removed, some added.
///
/// Drawing, erasing (whole or split), moving, recolouring, duplicating and
/// deleting are all expressible as an [InkEdit], which keeps undo/redo and
/// persistence uniform.
@immutable
class InkEdit {
  const InkEdit({
    required this.pageId,
    this.removed = const [],
    this.added = const [],
    this.removedItems = const [],
    this.addedItems = const [],
    this.label = '',
  });

  final String pageId;
  final List<RemovedStroke> removed;
  final List<Stroke> added;

  /// Images and text boxes, changed the same way as strokes.
  final List<RemovedItem> removedItems;
  final List<PageItem> addedItems;

  bool get touchesStrokes => removed.isNotEmpty || added.isNotEmpty;
  bool get touchesItems => removedItems.isNotEmpty || addedItems.isNotEmpty;

  /// Human-readable description ("Draw", "Erase"…), for menus and logs.
  final String label;

  bool get isEmpty => !touchesStrokes && !touchesItems;
}
