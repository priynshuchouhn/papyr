import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens.dart';

/// Picks any colour: a saturation/brightness square, a hue bar and a hex
/// field, all kept in step. Reports every change through [onChanged].
class ColorPicker extends StatefulWidget {
  const ColorPicker({super.key, required this.color, required this.onChanged, this.size = 200});

  final Color color;
  final ValueChanged<Color> onChanged;
  final double size;

  @override
  State<ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<ColorPicker> {
  late HSVColor _hsv = HSVColor.fromColor(widget.color);
  late final _hex = TextEditingController(text: hexOf(widget.color));
  final _hexFocus = FocusNode();

  @override
  void didUpdateWidget(ColorPicker old) {
    super.didUpdateWidget(old);
    if (widget.color.toARGB32() != _hsv.toColor().toARGB32()) {
      _hsv = HSVColor.fromColor(widget.color);
      if (!_hexFocus.hasFocus) _hex.text = hexOf(widget.color);
    }
  }

  @override
  void dispose() {
    _hex.dispose();
    _hexFocus.dispose();
    super.dispose();
  }

  void _set(HSVColor hsv, {bool fromHex = false}) {
    setState(() => _hsv = hsv);
    final color = hsv.toColor();
    if (!fromHex) _hex.text = hexOf(color);
    widget.onChanged(color);
  }

  void _squareAt(Offset p) {
    final s = (p.dx / widget.size).clamp(0.0, 1.0);
    final v = 1 - (p.dy / widget.size).clamp(0.0, 1.0);
    _set(_hsv.withSaturation(s).withValue(v));
  }

  void _hueAt(Offset p) => _set(_hsv.withHue((p.dx / widget.size).clamp(0.0, 1.0) * 359.9));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final size = widget.size;
    final hueColor = HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor();
    return SizedBox(
      width: size,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            key: const ValueKey('color-square'),
            onPanDown: (d) => _squareAt(d.localPosition),
            onPanUpdate: (d) => _squareAt(d.localPosition),
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        gradient: LinearGradient(colors: [Colors.white, hueColor]),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: _hsv.saturation * size - 7,
                    top: (1 - _hsv.value) * size - 7,
                    child: _Knob(color: _hsv.toColor()),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            key: const ValueKey('hue-bar'),
            onPanDown: (d) => _hueAt(d.localPosition),
            onPanUpdate: (d) => _hueAt(d.localPosition),
            child: SizedBox(
              height: 14,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        gradient: LinearGradient(
                          colors: [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h % 360, 1, 1).toColor()],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: _hsv.hue / 360 * size - 7,
                    top: 0,
                    child: _Knob(color: hueColor),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: _hsv.toColor(),
                  shape: BoxShape.circle,
                  border: Border.all(color: c.border),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('hex-field'),
                  controller: _hex,
                  focusNode: _hexFocus,
                  style: context.text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  decoration: const InputDecoration(prefixText: '#', isDense: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F#]')),
                    LengthLimitingTextInputFormatter(7),
                  ],
                  onChanged: (text) {
                    final color = parseHex(text);
                    if (color != null) _set(HSVColor.fromColor(color), fromHex: true);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Knob extends StatelessWidget {
  const _Knob({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2),
      boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 3)],
    ),
  );
}

/// "1F2430" for a colour (alpha left out).
String hexOf(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

/// Reads "#1F2430", "1f2430" or the short "1F3"; null if it is not a colour.
Color? parseHex(String text) {
  var t = text.trim().replaceFirst('#', '');
  if (t.length == 3) t = t.split('').map((ch) => '$ch$ch').join();
  if (t.length != 6) return null;
  final v = int.tryParse(t, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}
