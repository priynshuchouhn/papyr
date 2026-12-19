import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/widgets/color_picker.dart';
import '../../../../shared/widgets/context_menu.dart';
import '../../../drawing/geometry/shape_builder.dart';
import '../../../drawing/tools/tool_settings.dart';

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

/// A saved pen: its tool drawn in its colour, with a stroke of its width.
class PenChip extends StatelessWidget {
  const PenChip({super.key, required this.preset, required this.number, required this.selected, this.onTap});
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

/// A round colour with a ring around it when it is the one in use.
class ColorSwatchButton extends StatelessWidget {
  const ColorSwatchButton({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
    this.size = 32,
  });
  final int color;
  final bool selected;
  final VoidCallback onTap;

  /// The space it takes, and reacts to clicks in; the colour is 10 smaller.
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: 'Colour #${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: _Dot(size: size, color: Color(color | 0xFF000000), selected: selected),
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.size, required this.selected, this.color, this.gradient});
  final double size;
  final Color? color;
  final Gradient? gradient;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final d = size - 10;
    // A ring in the colour itself, unless that would not show on the bar.
    final tone = color ?? c.accent;
    final close = (tone.computeLuminance() - c.surfaceRaised.computeLuminance()).abs() < 0.08;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedContainer(
            duration: Motion.fast,
            width: d + 8,
            height: d + 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: (close ? c.textPrimary : tone).withValues(alpha: selected ? 1 : 0), width: 2),
            ),
          ),
          Container(
            width: d,
            height: d,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              gradient: gradient,
              border: Border.all(color: close ? c.borderStrong : const Color(0x24000000), width: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the colours window: a colour wheel, or the colour in use when it
/// is not on the bar.
class MoreColorsButton extends StatelessWidget {
  const MoreColorsButton({super.key, required this.current, required this.onPressed});
  final int? current;
  final VoidCallback onPressed;

  static const _wheel = SweepGradient(
    colors: [
      Color(0xFFFF5F57),
      Color(0xFFFFBD2E),
      Color(0xFF5FD068),
      Color(0xFF3DB8F5),
      Color(0xFF7C6CF2),
      Color(0xFFF25FB0),
      Color(0xFFFF5F57),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final color = current == null ? null : Color(current! | 0xFF000000);
    return Tooltip(
      message: 'More colours…',
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: _Dot(size: 32, color: color, gradient: color == null ? _wheel : null, selected: color != null),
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
                    ColorSwatchButton(color: c, selected: _color == c, onTap: () => _use(c)),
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
                        child: ColorSwatchButton(color: c, selected: _color == c, onTap: () => _use(c)),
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
