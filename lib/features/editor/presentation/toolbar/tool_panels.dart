import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/widgets/context_menu.dart';
import '../../../../shared/widgets/tool_button.dart';
import '../../../drawing/controller/drawing_controller.dart';
import '../../../drawing/geometry/shape_builder.dart';
import '../../../drawing/model/page_item.dart';
import '../../../drawing/model/stroke.dart';
import '../../../drawing/tools/tool_settings.dart';
import 'tool_art.dart';
import 'tool_options.dart';

/// The pop-ups the toolbar can open.
enum ToolPanel { options, more }

/// Frame shared by the toolbar's pop-ups.
class PanelFrame extends StatelessWidget {
  const PanelFrame({super.key, required this.child});
  final Widget child;

  static const width = 272.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: width,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.border, width: 0.5),
        boxShadow: const [BoxShadow(color: Color(0x29000000), blurRadius: 30, offset: Offset(0, 10))],
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Thickness, opacity and saved pens; eraser mode and size; or a word on
/// the laser pointer.
class ToolOptionsPanel extends StatelessWidget {
  const ToolOptionsPanel({super.key, required this.settings});
  final ToolSettings settings;

  static bool hasOptions(ToolKind tool) => tool.strokeTool != null || tool == ToolKind.eraser || tool == ToolKind.laser;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final tool = s.tool.strokeTool;
    if (tool != null) return _ink(context, tool);
    if (s.tool == ToolKind.eraser) return _eraser(context);
    return Text('Fades away, never saved', textAlign: TextAlign.center, style: context.text.bodySmall);
  }

  Widget _ink(BuildContext context, StrokeTool tool) {
    final c = context.colors;
    final s = settings;
    final widths = ToolSettings.widthPresets[tool]!;
    const samples = [1.6, 3.2, 5.4, 8.6];
    final opacity = s.opacityOf(tool);
    final canSave = !s.presets.contains(s.currentPen) && s.presets.length < ToolSettings.maxPresets;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (i, w) in widths.indexed)
              Expanded(
                child: _Choice(
                  tooltip: '${w.toStringAsFixed(1)} pt',
                  selected: s.config(tool).width == w,
                  onTap: () => s.setWidth(tool, w),
                  child: CustomPaint(
                    size: const Size(34, 28),
                    painter: StrokeSamplePainter(width: samples[i], color: c.textPrimary),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(width: 4),
            Text('Opacity', style: context.text.bodySmall),
            Expanded(
              // Adjusting it must not take the keyboard from the page.
              child: ExcludeFocus(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4,
                    activeTrackColor: c.accent,
                    inactiveTrackColor: c.border,
                    thumbColor: c.accent,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8, elevation: 0, pressedElevation: 0),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Slider(
                      value: opacity.clamp(0.1, 1),
                      min: 0.1,
                      semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                      onChanged: (v) => s.setOpacity(tool, (v * 100).roundToDouble() / 100),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 36,
              child: Text('${(opacity * 100).round()}%', textAlign: TextAlign.end, style: context.text.bodySmall),
            ),
            const SizedBox(width: 4),
          ],
        ),
        const SizedBox(height: 8),
        Divider(height: 1, color: c.border),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(width: 4),
            Expanded(child: Text('Saved pens', style: context.text.bodySmall)),
            ToolButton(
              icon: Icons.bookmark_add_outlined,
              tooltip: canSave
                  ? 'Save Current Pen'
                  : (s.presets.contains(s.currentPen)
                        ? 'This pen is saved'
                        : 'Saved pens are full (${ToolSettings.maxPresets})'),
              onPressed: canSave ? s.saveCurrentPen : null,
            ),
          ],
        ),
        if (s.presets.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              runSpacing: 4,
              children: [
                for (final (i, p) in s.presets.indexed)
                  ContextMenuRegion(
                    entries: () => [
                      MenuEntry('Remove Pen', icon: Icons.remove_circle_outline, onSelected: () => s.removePreset(p)),
                    ],
                    child: PenChip(preset: p, number: i + 1, selected: s.isCurrent(p), onTap: () => s.applyPreset(p)),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _eraser(BuildContext context) {
    final c = context.colors;
    final s = settings;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            for (final mode in EraserMode.values)
              Expanded(
                child: _Choice(
                  height: 32,
                  selected: s.eraserMode == mode,
                  onTap: () => s.eraserMode = mode,
                  child: Text(mode.label, style: context.text.labelLarge),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final r in ToolSettings.eraserSizes)
              Expanded(
                child: _Choice(
                  tooltip: '${r.toStringAsFixed(1)} pt',
                  selected: s.eraserRadius == r,
                  onTap: () => s.eraserRadius = r,
                  child: Container(
                    width: 6 + r * 0.65,
                    height: 6 + r * 0.65,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: c.textPrimary, width: 1.5),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The tools that are not on the bar, the options of the one in use, and
/// how the bar itself behaves.
class MoreToolsPanel extends StatelessWidget {
  const MoreToolsPanel({super.key, required this.drawing, required this.onClose, this.onInsertPage});
  final DrawingController drawing;
  final VoidCallback onClose;
  final VoidCallback? onInsertPage;

  static const tools = [ToolKind.select, ToolKind.shape, ToolKind.text];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = drawing.settings;
    final divider = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Divider(height: 1, color: c.border),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final tool in tools)
              Expanded(
                child: _Choice(
                  tooltip: '${tool.label}  (${tool.shortcut})',
                  selected: s.tool == tool,
                  onTap: () {
                    s.tool = tool;
                    // Shapes and text have more to choose below.
                    if (tool == ToolKind.select) onClose();
                  },
                  child: Icon(toolIcon(tool), size: 20, color: s.tool == tool ? c.accent : c.textPrimary),
                ),
              ),
            if (onInsertPage != null)
              Expanded(
                child: _Choice(
                  tooltip: 'Add page',
                  selected: false,
                  onTap: () {
                    onClose();
                    onInsertPage!();
                  },
                  child: Icon(Icons.note_add_outlined, size: 20, color: c.textPrimary),
                ),
              ),
          ],
        ),
        if (s.tool == ToolKind.shape) ...[
          divider,
          Row(
            children: [
              for (final shape in ShapeKind.values)
                Expanded(
                  child: _Choice(
                    tooltip: '${shape.label} (hold ⇧ to constrain)',
                    selected: s.shape == shape,
                    onTap: () => s.shape = shape,
                    child: Icon(shapeIcon(shape), size: 20, color: s.shape == shape ? c.accent : c.textPrimary),
                  ),
                ),
            ],
          ),
        ],
        if (s.tool == ToolKind.text) ...[
          divider,
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final f in TextItem.fontSizes)
                _Choice(
                  width: 40,
                  height: 32,
                  tooltip: '${f.round()} pt',
                  selected: (drawing.editing?.item.fontSize ?? s.textFontSize) == f,
                  onTap: () => drawing.setTextStyle(fontSize: f),
                  child: Text('${f.round()}', style: context.text.labelLarge),
                ),
            ],
          ),
        ],
        divider,
        Row(
          children: [
            const SizedBox(width: 4),
            Expanded(child: Text('Toolbar position', style: context.text.bodySmall)),
            for (final dock in ToolbarDock.values)
              ToolButton(
                icon: switch (dock) {
                  ToolbarDock.bottom => Icons.border_bottom,
                  ToolbarDock.left => Icons.border_left,
                  ToolbarDock.right => Icons.border_right,
                  ToolbarDock.top => Icons.border_top,
                },
                tooltip: dock.label,
                selected: s.toolbarDock == dock,
                onPressed: () {
                  onClose();
                  s.openToolbar(dock);
                },
              ),
          ],
        ),
        MergeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => s.hideToolbarWhileWriting = !s.hideToolbarWhileWriting,
            child: Row(
              children: [
                const SizedBox(width: 4),
                Expanded(child: Text('Hide while writing', style: context.text.bodySmall)),
                ExcludeFocus(
                  child: Transform.scale(
                    scale: 0.7,
                    alignment: Alignment.centerRight,
                    child: Switch(
                      value: s.hideToolbarWhileWriting,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) => s.hideToolbarWhileWriting = v,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.selected,
    required this.onTap,
    required this.child,
    this.tooltip,
    this.height = 44,
    this.width,
  });
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final String? tooltip;
  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final button = Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? c.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            width: width,
            height: height,
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}
