import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/widgets/tool_button.dart';
import '../../../drawing/controller/drawing_controller.dart';
import '../../../drawing/model/page_item.dart';
import '../../../drawing/model/stroke.dart';
import '../../../drawing/tools/tool_settings.dart';
import '../../application/viewport_controller.dart';
import 'tool_options.dart';

/// What can be done with the selection, shown next to it: recolour, edit,
/// link, crop, rotate, play, duplicate and delete.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.drawing,
    required this.viewport,
    required this.pageIndexOf,
    required this.clearArea,
    this.onLink,
    this.onFollowLink,
    this.onRestoreProportions,
    this.onPlayAudio,
  });

  final DrawingController drawing;
  final ViewportController viewport;

  /// Position of a page by id, or −1 if it is gone.
  final int Function(String pageId) pageIndexOf;

  /// Where the bar may go (the toolbar's side is left out).
  final Rect clearArea;

  /// Asks which page a selected text box should link to.
  final void Function(String pageId, TextItem item)? onLink;
  final void Function(String targetPageId)? onFollowLink;

  /// Gives the selected image back the proportions of its picture.
  final void Function(ImageItem image)? onRestoreProportions;

  /// Plays the recording from when the selected ink was written.
  final void Function(AudioStamp stamp)? onPlayAudio;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([drawing, drawing.live, viewport, viewport.moves]),
    builder: (context, _) {
      final selection = drawing.selection;
      final crop = drawing.cropping;
      // Out of the way while the selection is dragged or resized.
      if (selection == null && crop == null || drawing.isGestureActive) return const SizedBox.shrink();
      final (pageId, bounds) = crop != null ? (crop.pageId, crop.fullRect) : (selection!.pageId, selection.bounds);
      final target = viewport.viewRectOf(pageIndexOf(pageId), bounds);
      if (target == null || !target.overlaps(clearArea)) return const SizedBox.shrink();
      return CustomSingleChildLayout(
        delegate: _BesideSelection(target: target.inflate(12), area: clearArea),
        child: _bar(context, crop != null ? _cropActions(context) : _actions(context, selection!)),
      );
    },
  );

  Widget _bar(BuildContext context, List<Widget> children) {
    final c = context.colors;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border, width: 0.5),
        boxShadow: const [BoxShadow(color: Color(0x24000000), blurRadius: 20, offset: Offset(0, 6))],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }

  List<Widget> _cropActions(BuildContext context) => [
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text('Drag the handles, or drag inside to move', style: context.text.bodySmall),
    ),
    const _Separator(),
    TextButton(onPressed: drawing.resetCrop, child: const Text('Reset')),
    TextButton(onPressed: drawing.cancelCrop, child: const Text('Cancel')),
    Padding(
      padding: const EdgeInsets.only(left: 4),
      child: FilledButton(onPressed: drawing.finishCrop, child: const Text('Done')),
    ),
  ];

  List<Widget> _actions(BuildContext context, InkSelection selection) => [
    Padding(
      padding: const EdgeInsets.only(left: 6, right: 4),
      child: Text('${selection.count} selected', style: context.text.labelMedium),
    ),
    // Colour applies to ink and text; images have none.
    if (selection.ids.isNotEmpty || drawing.selectedTextItems.isNotEmpty) ...[
      for (final color in ToolSettings.inkPalette.take(6))
        ColorSwatchButton(color: color, size: 28, selected: false, onTap: () => drawing.recolorSelection(color)),
      const _Separator(),
    ],
    if (selection.isSingleItem && drawing.selectedTextItems.isNotEmpty) ...[
      ToolButton(
        icon: Icons.edit_note,
        tooltip: 'Edit text (or double-click it)',
        onPressed: () => drawing.editTextItem(selection.pageId, selection.itemIds.single),
      ),
      ..._linkButtons(selection.pageId, drawing.selectedTextItems.single),
    ],
    if (drawing.selectedImage case final image?) ...[
      ToolButton(icon: Icons.crop, tooltip: 'Crop  (Return when done)', onPressed: drawing.startCrop),
      ToolButton(icon: Icons.rotate_left, tooltip: 'Rotate left', onPressed: () => drawing.rotateSelectedImage(-1)),
      ToolButton(icon: Icons.rotate_right, tooltip: 'Rotate right', onPressed: () => drawing.rotateSelectedImage(1)),
      ToolButton(
        icon: image.lockAspect ? Icons.lock_outline : Icons.lock_open,
        tooltip: image.lockAspect
            ? 'Proportions locked (⇧-drag to stretch)'
            : 'Proportions unlocked (⇧-drag to keep them)',
        selected: image.lockAspect,
        onPressed: () => drawing.setImageAspectLock(!image.lockAspect),
      ),
      if (onRestoreProportions != null)
        ToolButton(
          icon: Icons.aspect_ratio,
          tooltip: 'Original proportions',
          onPressed: () => onRestoreProportions!(image),
        ),
      const _Separator(),
    ],
    if ((onPlayAudio, drawing.selectionAudio) case (final play?, final stamp?)) ...[
      ToolButton(
        icon: Icons.play_circle_outline,
        tooltip: 'Play the audio from when this was written',
        onPressed: () => play(stamp),
      ),
      const _Separator(),
    ],
    ToolButton(icon: Icons.copy_all_outlined, tooltip: 'Duplicate', onPressed: drawing.duplicateSelection),
    ToolButton(icon: Icons.delete_outline, tooltip: 'Delete', onPressed: drawing.deleteSelection),
  ];

  List<Widget> _linkButtons(String pageId, TextItem item) {
    final target = item.link;
    final number = target == null ? null : _pageNumber(target);
    return [
      if (onLink != null)
        ToolButton(
          icon: Icons.link,
          tooltip: target == null ? 'Link to a page…' : 'Change link…',
          onPressed: () => onLink!(pageId, item),
        ),
      if (target != null) ...[
        ToolButton(
          icon: Icons.north_east,
          tooltip: number == null ? 'The linked page was deleted' : 'Go to page $number (or ⌘-click the text)',
          onPressed: number == null || onFollowLink == null ? null : () => onFollowLink!(target),
        ),
        ToolButton(
          icon: Icons.link_off,
          tooltip: 'Remove link',
          onPressed: () => drawing.setLink(pageId, item.id, null),
        ),
      ],
    ];
  }

  int? _pageNumber(String pageId) {
    final i = pageIndexOf(pageId);
    return i < 0 ? null : i + 1;
  }
}

/// Above the selection if there is room, else below it, else over its top.
class _BesideSelection extends SingleChildLayoutDelegate {
  const _BesideSelection({required this.target, required this.area});
  final Rect target;
  final Rect area;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.max(0, area.width), maxHeight: math.max(0, area.height));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = (target.center.dx - child.width / 2)
        .clamp(area.left, math.max(area.left, area.right - child.width))
        .toDouble();
    final above = target.top - child.height, below = target.bottom;
    final double y;
    if (above >= area.top) {
      y = math.min(above, area.bottom - child.height);
    } else if (below + child.height <= area.bottom) {
      y = math.max(below, area.top);
    } else {
      y = area.top;
    }
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_BesideSelection old) => old.target != target || old.area != area;
}

class _Separator extends StatelessWidget {
  const _Separator();

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 6), color: context.colors.border);
}
