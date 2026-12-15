import 'package:flutter/material.dart';

import '../../../app/theme/tokens.dart';
import '../../../shared/widgets/color_picker.dart';
import '../../../shared/widgets/context_menu.dart';
import '../../../shared/widgets/tool_button.dart';
import '../../drawing/controller/drawing_controller.dart';
import '../../drawing/geometry/shape_builder.dart';
import '../../drawing/model/page_item.dart';
import '../../drawing/model/stroke.dart';
import '../../drawing/tools/tool_settings.dart';

IconData toolIcon(ToolKind tool) => switch (tool) {
  ToolKind.pen => Icons.edit_outlined,
  ToolKind.pencil => Icons.draw_outlined,
  ToolKind.highlighter => Icons.border_color_outlined,
  ToolKind.eraser => Icons.auto_fix_normal_outlined,
  ToolKind.select => Icons.highlight_alt,
  ToolKind.lasso => Icons.gesture,
  ToolKind.shape => Icons.category_outlined,
  ToolKind.text => Icons.text_fields,
  ToolKind.laser => Icons.flare,
};

IconData shapeIcon(ShapeKind shape) => switch (shape) {
  ShapeKind.line => Icons.horizontal_rule,
  ShapeKind.arrow => Icons.arrow_right_alt,
  ShapeKind.rectangle => Icons.crop_square,
  ShapeKind.ellipse => Icons.circle_outlined,
};

/// Floating palette: tools on the left, options for the active tool on the right.
class ToolPalette extends StatelessWidget {
  const ToolPalette({
    super.key,
    required this.drawing,
    this.pageNumberOf,
    this.onLink,
    this.onFollowLink,
    this.onToggleRuler,
    this.onRestoreProportions,
    this.onPlayAudio,
  });

  /// Plays the recording from when the selected ink was written.
  final void Function(AudioStamp stamp)? onPlayAudio;

  /// Shows or hides the ruler on the current page.
  final VoidCallback? onToggleRuler;

  /// Gives the selected image back the proportions of its picture.
  final void Function(ImageItem image)? onRestoreProportions;

  final DrawingController drawing;

  /// 1-based number of a page by id, or null if it is gone.
  final int? Function(String pageId)? pageNumberOf;

  /// Asks which page a selected text box should link to.
  final void Function(String pageId, TextItem item)? onLink;
  final void Function(String targetPageId)? onFollowLink;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListenableBuilder(
      listenable: Listenable.merge([drawing.settings, drawing]),
      builder: (context, _) {
        final s = drawing.settings;
        return Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: c.surfaceRaised,
            borderRadius: BorderRadius.circular(Radii.lg + 2),
            border: Border.all(color: c.border),
            boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 16, offset: Offset(0, 4))],
          ),
          // In a narrow window (an iPad upright, a small Mac window) the
          // bar scrolls sideways instead of running off the edge.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final tool in ToolKind.values)
                  ToolButton(
                    icon: toolIcon(tool),
                    tooltip: '${tool.label}  (${tool.shortcut})',
                    selected: s.tool == tool,
                    onPressed: () => s.tool = tool,
                  ),
                if (onToggleRuler != null)
                  ToolButton(
                    icon: Icons.straighten,
                    tooltip: drawing.ruler == null ? 'Show ruler  (U)' : 'Hide ruler  (U)',
                    selected: drawing.ruler != null,
                    onPressed: onToggleRuler,
                  ),
                const _Separator(),
                ..._options(context, s),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _options(BuildContext context, ToolSettings s) {
    final selection = drawing.selection;
    switch (s.tool) {
      case ToolKind.pen || ToolKind.pencil || ToolKind.highlighter:
        final tool = s.activeInkTool;
        final palette = tool == StrokeTool.highlighter ? ToolSettings.highlighterPalette : ToolSettings.inkPalette;
        return [
          ..._colors(
            context,
            s,
            palette: palette.take(6).toList(),
            current: s.config(tool).color,
            onPick: (color) => s.setColor(tool, color),
          ),
          const _Separator(),
          for (final w in ToolSettings.widthPresets[tool]!)
            _WidthDot(
              width: w,
              maxWidth: ToolSettings.widthPresets[tool]!.last,
              color: s.config(tool).color,
              selected: s.config(tool).width == w,
              onTap: () => s.setWidth(tool, w),
            ),
          const _Separator(),
          ..._pens(context, s),
        ];
      case ToolKind.shape:
        return [
          for (final shape in ShapeKind.values)
            ToolButton(
              icon: shapeIcon(shape),
              tooltip: '${shape.label} (hold ⇧ to constrain)',
              selected: s.shape == shape,
              onPressed: () => s.shape = shape,
            ),
          const _Separator(),
          ..._colors(
            context,
            s,
            palette: ToolSettings.inkPalette.take(6).toList(),
            current: s.config(StrokeTool.pen).color,
            onPick: (color) => s.setColor(StrokeTool.pen, color),
          ),
        ];
      case ToolKind.text:
        final editing = drawing.editing?.item;
        final selected = drawing.selectedTextItems;
        final size = editing?.fontSize ?? (selected.isNotEmpty ? selected.first.fontSize : s.textFontSize);
        final color = editing?.color ?? (selected.isNotEmpty ? selected.first.color : s.textColor);
        return [
          ..._colors(
            context,
            s,
            palette: ToolSettings.inkPalette.take(6).toList(),
            current: color,
            onPick: (c) => drawing.setTextStyle(color: c),
          ),
          const _Separator(),
          for (final f in TextItem.fontSizes)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: ChoiceChip(
                label: Text('${f.round()}'),
                tooltip: '${f.round()} pt',
                selected: size == f,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => drawing.setTextStyle(fontSize: f),
              ),
            ),
        ];
      case ToolKind.laser:
        return [
          for (final color in ToolSettings.laserPalette)
            _Swatch(color: color, selected: s.laserColor == color, onTap: () => s.laserColor = color),
          const _Separator(),
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 10),
            child: Text('Fades away, never saved', style: context.text.bodySmall),
          ),
        ];
      case ToolKind.eraser:
        return [
          for (final mode in EraserMode.values)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ChoiceChip(
                label: Text(mode.label),
                selected: s.eraserMode == mode,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => s.eraserMode = mode,
              ),
            ),
          const _Separator(),
          for (final r in ToolSettings.eraserSizes)
            _WidthDot(
              width: r,
              maxWidth: ToolSettings.eraserSizes.last,
              color: 0xFF9B968D,
              selected: s.eraserRadius == r,
              onTap: () => s.eraserRadius = r,
              outlined: true,
            ),
        ];
      case ToolKind.select || ToolKind.lasso:
        if (drawing.cropping != null) {
          return [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('Drag the handles, or drag inside to move', style: context.text.bodySmall),
            ),
            const _Separator(),
            TextButton(onPressed: drawing.resetCrop, child: const Text('Reset')),
            TextButton(onPressed: drawing.cancelCrop, child: const Text('Cancel')),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 4),
              child: FilledButton(onPressed: drawing.finishCrop, child: const Text('Done')),
            ),
          ];
        }
        if (selection == null) {
          return [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                s.tool == ToolKind.lasso ? 'Draw around ink, images or text' : 'Click an item, or drag a box',
                style: context.text.bodySmall,
              ),
            ),
          ];
        }
        return [
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 4),
            child: Text('${selection.count} selected', style: context.text.labelMedium),
          ),
          // Colour applies to ink and text; images have none.
          if (selection.ids.isNotEmpty || drawing.selectedTextItems.isNotEmpty) ...[
            for (final color in ToolSettings.inkPalette.take(6))
              _Swatch(color: color, selected: false, onTap: () => drawing.recolorSelection(color)),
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
            ToolButton(
              icon: Icons.rotate_left,
              tooltip: 'Rotate left',
              onPressed: () => drawing.rotateSelectedImage(-1),
            ),
            ToolButton(
              icon: Icons.rotate_right,
              tooltip: 'Rotate right',
              onPressed: () => drawing.rotateSelectedImage(1),
            ),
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
    }
  }
}

extension on ToolPalette {
  List<Widget> _linkButtons(String pageId, TextItem item) {
    final target = item.link;
    final number = target == null ? null : pageNumberOf?.call(target);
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
}

extension on ToolPalette {
  /// Built-in swatches, the newest custom colours, and a button for more.
  List<Widget> _colors(
    BuildContext context,
    ToolSettings s, {
    required List<int> palette,
    required int current,
    required ValueChanged<int> onPick,
  }) {
    final custom = s.customColors.where((c) => !palette.contains(c)).take(3).toList();
    final shown = {...palette, ...custom};
    return [
      for (final color in palette) _Swatch(color: color, selected: current == color, onTap: () => onPick(color)),
      for (final color in custom)
        ContextMenuRegion(
          entries: () => [
            MenuEntry('Remove Colour', icon: Icons.remove_circle_outline, onSelected: () => s.removeCustomColor(color)),
          ],
          child: _Swatch(color: color, selected: current == color, onTap: () => onPick(color)),
        ),
      _MoreColors(
        // A colour in use but not on the bar shows in the button.
        current: shown.contains(current) ? null : current,
        onPressed: () async {
          final picked = await showColorChooser(context, settings: s, palette: palette, current: current);
          if (picked != null) onPick(picked);
        },
      ),
    ];
  }

  /// Saved pens: the first four on the bar, all of them in the menu.
  List<Widget> _pens(BuildContext context, ToolSettings s) {
    final presets = s.presets;
    final canSave = !presets.contains(s.currentPen) && presets.length < ToolSettings.maxPresets;
    return [
      for (final (i, p) in presets.take(4).indexed)
        ContextMenuRegion(
          entries: () => [
            MenuEntry('Remove Pen', icon: Icons.remove_circle_outline, onSelected: () => s.removePreset(p)),
          ],
          child: _PenChip(preset: p, number: i + 1, selected: s.isCurrent(p), onTap: () => s.applyPreset(p)),
        ),
      PopupMenuButton<VoidCallback>(
        tooltip: 'Saved pens',
        icon: Icon(Icons.expand_more, size: 18, color: context.colors.textSecondary),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 220),
        onSelected: (action) => action(),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: s.saveCurrentPen,
            enabled: canSave,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bookmark_add_outlined, size: 18),
              title: Text(
                presets.length >= ToolSettings.maxPresets
                    ? 'Saved pens are full (${ToolSettings.maxPresets})'
                    : canSave
                    ? 'Save Current Pen'
                    : 'This pen is saved',
              ),
            ),
          ),
          if (presets.isNotEmpty) const PopupMenuDivider(),
          for (final (i, p) in presets.indexed)
            PopupMenuItem(
              value: () => s.applyPreset(p),
              child: Row(
                children: [
                  _PenChip(preset: p, number: i + 1, selected: s.isCurrent(p)),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${p.toolKind.label}, ${p.width.toStringAsFixed(1)} pt')),
                  const SizedBox(width: 12),
                  Text('${i + 1}', style: context.text.labelSmall?.copyWith(color: context.colors.textTertiary)),
                  IconButton(
                    tooltip: 'Remove',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () {
                      Navigator.of(context).pop();
                      s.removePreset(p);
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    ];
  }
}

/// A saved pen: its tool drawn in its colour, with a stroke of its width.
class _PenChip extends StatelessWidget {
  const _PenChip({required this.preset, required this.number, required this.selected, this.onTap});
  final PenPreset preset;
  final int number;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final max = ToolSettings.widthPresets[preset.tool]!.last;
    final chip = Container(
      width: 30,
      height: 30,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: BoxDecoration(
        color: selected ? c.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(toolIcon(preset.toolKind), size: 15, color: Color(preset.color)),
          const SizedBox(height: 2),
          Container(
            width: 16,
            height: (1.5 + 3.5 * preset.width / max).clamp(1.5, 5),
            decoration: BoxDecoration(color: Color(preset.color), borderRadius: BorderRadius.circular(2)),
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return Tooltip(
      message: '${preset.toolKind.label}, ${preset.width.toStringAsFixed(1)} pt  ($number)',
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(cursor: SystemMouseCursors.click, child: chip),
      ),
    );
  }
}

/// Opens the colours window; a rainbow ring, or the colour in use when it
/// is not on the bar.
class _MoreColors extends StatelessWidget {
  const _MoreColors({required this.current, required this.onPressed});
  final int? current;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: 'More colours…',
      child: GestureDetector(
        onTap: onPressed,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.symmetric(horizontal: 2.5),
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: current == null ? null : Border.all(color: c.accent, width: 2),
              gradient: current != null
                  ? null
                  : const SweepGradient(
                      colors: [
                        Color(0xFFFF3B30),
                        Color(0xFFFFCC00),
                        Color(0xFF34C759),
                        Color(0xFF0A84FF),
                        Color(0xFFAF52DE),
                        Color(0xFFFF3B30),
                      ],
                    ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: current == null ? c.surfaceRaised : Color(current!),
                shape: BoxShape.circle,
              ),
              child: current == null ? Icon(Icons.add, size: 11, color: c.textSecondary) : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// The colours window: built-in and custom colours, and a picker for any
/// other. Returns the colour chosen, or null.
Future<int?> showColorChooser(
  BuildContext context, {
  required ToolSettings settings,
  required List<int> palette,
  required int current,
}) => showDialog<int>(
  context: context,
  builder: (context) => _ColorChooser(settings: settings, palette: palette, current: current),
);

class _ColorChooser extends StatefulWidget {
  const _ColorChooser({required this.settings, required this.palette, required this.current});
  final ToolSettings settings;
  final List<int> palette;
  final int current;

  @override
  State<_ColorChooser> createState() => _ColorChooserState();
}

class _ColorChooserState extends State<_ColorChooser> {
  late int _color = widget.current | 0xFF000000;

  void _use(int color) => Navigator.of(context).pop(color);

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return AlertDialog(
      title: const Text('Colours'),
      content: ListenableBuilder(
        listenable: s,
        builder: (context, _) => SizedBox(
          width: 236,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                children: [
                  for (final c in {...widget.palette, ...ToolSettings.inkPalette})
                    _Swatch(color: c, selected: _color == c, onTap: () => _use(c)),
                ],
              ),
              const SizedBox(height: 12),
              Text('My colours', style: context.text.labelMedium),
              const SizedBox(height: 6),
              if (s.customColors.isEmpty)
                Text('Mix a colour below and add it here.', style: context.text.bodySmall)
              else
                Wrap(
                  children: [
                    for (final c in s.customColors)
                      ContextMenuRegion(
                        entries: () => [
                          MenuEntry(
                            'Remove Colour',
                            icon: Icons.remove_circle_outline,
                            onSelected: () => s.removeCustomColor(c),
                          ),
                        ],
                        child: _Swatch(color: c, selected: _color == c, onTap: () => _use(c)),
                      ),
                  ],
                ),
              const SizedBox(height: 14),
              ColorPicker(color: Color(_color), size: 236, onChanged: (c) => setState(() => _color = c.toARGB32())),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            s.addCustomColor(_color);
            _use(_color);
          },
          child: const Text('Add to My Colours'),
        ),
        FilledButton(onPressed: () => _use(_color), child: const Text('Use')),
      ],
    );
  }
}

class _Separator extends StatelessWidget {
  const _Separator();

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 6), color: context.colors.border);
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.selected, required this.onTap});
  final int color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Colour #${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: Motion.fast,
            width: 22,
            height: 22,
            margin: const EdgeInsets.symmetric(horizontal: 2.5),
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: selected ? c.accent : Colors.transparent, width: 2),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Color(color),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WidthDot extends StatelessWidget {
  const _WidthDot({
    required this.width,
    required this.maxWidth,
    required this.color,
    required this.selected,
    required this.onTap,
    this.outlined = false,
  });

  final double width;
  final double maxWidth;
  final int color;
  final bool selected;
  final VoidCallback onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = 4 + 12 * (width / maxWidth);
    return Tooltip(
      message: '${width.toStringAsFixed(1)} pt',
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: Container(
              width: d,
              height: d,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: outlined ? null : Color(color),
                border: outlined ? Border.all(color: c.textSecondary, width: 1.2) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
