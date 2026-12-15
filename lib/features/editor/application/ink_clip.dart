import 'dart:typed_data';
import 'dart:ui';

import '../../drawing/model/page_item.dart';
import '../../drawing/model/stroke.dart';

/// Copied ink, images and text, kept as vectors so they paste into any page
/// of any notebook exactly as they were.
class InkClip {
  const InkClip({
    required this.documentId,
    required this.pageId,
    required this.strokes,
    required this.items,
    required this.bounds,
    required this.assets,
  });

  /// Where it was copied from (pasting back there offsets the copy).
  final String documentId;
  final String pageId;
  final List<Stroke> strokes;
  final List<PageItem> items;
  final Rect bounds;

  /// Bytes of the images used, by asset name, so they can be added to
  /// another notebook.
  final Map<String, Uint8List> assets;

  bool get isEmpty => strokes.isEmpty && items.isEmpty;
}

/// The app's own clipboard. [changeCount] is the system clipboard's counter
/// right after the copy; if it moved on, something newer was copied and the
/// system clipboard wins.
class InkClipboard {
  InkClip? clip;
  int? changeCount;
}
