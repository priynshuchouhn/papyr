import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind, lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../../app/theme/tokens.dart';
import '../../../../shared/widgets/context_menu.dart';
import '../../../../shared/widgets/tool_button.dart';
import '../../../drawing/controller/drawing_controller.dart';
import '../../../drawing/model/stroke.dart';
import '../../../drawing/tools/tool_settings.dart';
import 'tool_art.dart';
import 'tool_options.dart';
import 'tool_panels.dart';
import 'toolbar_layout.dart';

/// The floating toolbar: tools drawn as objects, colours, and pop-ups for
/// everything else. It keeps one size whatever the tool, can be dragged to
/// any edge, shrinks to a round button in a corner, and fades away while
/// the pen is down (for writing under it, and for clean screen recordings).
///
/// Fills the editor; only the bar and its pop-up react to the pointer.
class EditorToolbar extends StatefulWidget {
  const EditorToolbar({
    super.key,
    required this.drawing,
    required this.layout,
    required this.onToggleRuler,
    this.onInsertPage,
    this.reduceMotion,
  });

  final DrawingController drawing;
  final ToolbarLayout layout;

  /// Shows or hides the ruler on the current page.
  final VoidCallback onToggleRuler;
  final VoidCallback? onInsertPage;

  /// Asks the system whether to avoid motion, where Flutter cannot tell.
  final Future<bool> Function()? reduceMotion;

  /// How long after the pen lifts the bar comes back.
  static const returnDelay = Duration(milliseconds: 900);

  @override
  State<EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends State<EditorToolbar> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  static const _moveCurve = Cubic(0.22, 1, 0.36, 1);

  /// Where the bar was when the running move began.
  Rect? _from;
  double _fromRadius = 26;

  /// The pointer while the bar is dragged.
  Offset? _drag;

  ToolPanel? _panel;
  bool _away = false;
  Timer? _awayTimer;
  bool _systemReduceMotion = false;
  late final AppLifecycleListener _lifecycle;

  DrawingController get _drawing => widget.drawing;
  ToolSettings get _settings => widget.drawing.settings;
  ToolbarLayout get _layout => widget.layout;

  @override
  void initState() {
    super.initState();
    _drawing.marking.addListener(_onMarking);
    _lifecycle = AppLifecycleListener(onResume: _askReduceMotion);
    _askReduceMotion();
  }

  @override
  void didUpdateWidget(EditorToolbar old) {
    super.didUpdateWidget(old);
    if (old.drawing != widget.drawing) {
      old.drawing.marking.removeListener(_onMarking);
      widget.drawing.marking.addListener(_onMarking);
    }
    if (old.layout.dock != _layout.dock || old.layout.corner != _layout.corner) {
      if (_drag == null) {
        final from = _rectIn(old.layout), radius = _radiusIn(old.layout);
        // From edge to edge it goes as a round button, as when dragged.
        final wasOpen = old.layout.corner == null && from.longestSide > 100;
        _rounding = wasOpen && _layout.corner == null;
        _startMove(from, radius);
      }
      _panel = null;
    }
  }

  @override
  void dispose() {
    _drawing.marking.removeListener(_onMarking);
    _awayTimer?.cancel();
    _lifecycle.dispose();
    _move.dispose();
    super.dispose();
  }

  void _askReduceMotion() {
    widget.reduceMotion?.call().then((value) {
      if (mounted && value != _systemReduceMotion) setState(() => _systemReduceMotion = value);
    });
  }

  bool get _still =>
      _systemReduceMotion ||
      MediaQuery.disableAnimationsOf(context) ||
      View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

  // ------------------------------------------------------------- position

  bool get _isShrunk => _drag != null || _layout.corner != null;

  Rect _targetIn(ToolbarLayout layout) =>
      _drag == null ? layout.rect : Rect.fromCenter(center: _drag!, width: 64, height: 64);

  double get _t => _moveCurve.transform(_move.value);

  /// Whether the running move turns the bar into a round button on its way.
  bool _rounding = false;

  late final _roundingFade = _move.drive(CurveTween(curve: const Interval(0.45, 0.9)));

  Rect _rectIn(ToolbarLayout layout) {
    final from = _from, to = _targetIn(layout);
    if (from == null || _move.value == 1) return to;
    if (!_rounding) return Rect.lerp(from, to, _t)!;
    const small = Size.square(ToolbarLayout.shrunk);
    final t = Curves.easeInOut.transform(_move.value);
    final size = t < 0.45 ? Size.lerp(from.size, small, t / 0.45)! : Size.lerp(small, to.size, (t - 0.45) / 0.55)!;
    return Rect.fromCenter(center: Offset.lerp(from.center, to.center, t)!, width: size.width, height: size.height);
  }

  double _radiusIn(ToolbarLayout layout) =>
      lerpDouble(_fromRadius, _drag != null || layout.corner != null ? 32 : 26 * layout.scaleOn(layout.dock), _t)!;

  void _startMove(Rect from, double radius) {
    _from = from;
    _fromRadius = radius;
    _still ? _move.value = 1 : _move.forward(from: 0);
  }

  Offset _local(Offset global) => (context.findRenderObject()! as RenderBox).globalToLocal(global);

  void _dragStart(DragStartDetails d) {
    final from = _rectIn(_layout), radius = _radiusIn(_layout);
    setState(() {
      _rounding = false;
      _panel = null;
      _drag = _local(d.globalPosition);
      _startMove(from, radius);
    });
  }

  void _dragEnd() {
    final at = _drag;
    if (at == null) return;
    final from = _rectIn(_layout), radius = _radiusIn(_layout);
    final drop = _layout.droppedAt(at);
    setState(() {
      _rounding = false;
      _startMove(from, radius);
      _drag = null;
    });
    final corner = drop.corner;
    if (corner != null) {
      _settings.shrinkToolbar(corner);
    } else {
      _settings.openToolbar(drop.dock);
    }
  }

  // --------------------------------------------------------------- hiding

  void _onMarking() {
    _awayTimer?.cancel();
    if (_drawing.marking.value) {
      if (_panel != null) setState(() => _panel = null);
      if (_settings.hideToolbarWhileWriting && !_away) {
        // Not for a dot or a tap.
        _awayTimer = Timer(const Duration(milliseconds: 120), () => setState(() => _away = true));
      }
    } else if (_away) {
      _awayTimer = Timer(EditorToolbar.returnDelay, () => setState(() => _away = false));
    }
  }

  // ---------------------------------------------------------------- tools

  void _pick(ToolKind tool) {
    if (_settings.tool == tool) {
      if (!ToolOptionsPanel.hasOptions(tool)) return;
      setState(() => _panel = _panel == ToolPanel.options ? null : ToolPanel.options);
    } else {
      setState(() => _panel = null);
      _settings.tool = tool;
    }
  }

  void _closePanel() {
    if (_panel != null) setState(() => _panel = null);
  }

  Color _colorOf(ToolArt art) => Color(
    switch (art) {
          ToolArt.pen => _settings.config(StrokeTool.pen).color,
          ToolArt.pencil => _settings.config(StrokeTool.pencil).color,
          ToolArt.highlighter => _settings.config(StrokeTool.highlighter).color,
          ToolArt.laser => _settings.laserColor,
          _ => 0xFF000000,
        } |
        0xFF000000,
  );

  Duration _timed(int ms) => _still ? Duration.zero : Duration(milliseconds: ms);

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final drop = _drag == null ? null : _layout.droppedAt(_drag!);
    return ListenableBuilder(
      listenable: Listenable.merge([_settings, _drawing, _drawing.history]),
      builder: (context, _) {
        // A shortcut may have left a pop-up without its tool.
        final panel = _panel == ToolPanel.options && !ToolOptionsPanel.hasOptions(_settings.tool) ? null : _panel;
        return Stack(
          children: [
            AnimatedPositioned.fromRect(
              rect: (drop ?? _layout).rect,
              duration: _timed(220),
              curve: Motion.curve,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: drop == null ? 0 : 1,
                  duration: Motion.fast,
                  child: const _DropOutline(),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: _move,
              child: _content(context),
              builder: (context, content) {
                final rect = _rectIn(_layout);
                return Positioned.fromRect(
                  rect: rect,
                  child: IgnorePointer(
                    ignoring: _away,
                    child: AnimatedOpacity(
                      opacity: _away ? 0 : 1,
                      duration: _timed(220),
                      child: _tray(context, _radiusIn(_layout), content!),
                    ),
                  ),
                );
              },
            ),
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: _timed(160),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(animation), child: child),
                ),
                child: panel == null || _isShrunk || _away
                    ? const SizedBox.shrink()
                    : CustomSingleChildLayout(
                        key: ValueKey((panel, _settings.tool.strokeTool == null ? _settings.tool : ToolKind.pen)),
                        delegate: _PanelPosition(layout: _layout, anchor: _anchor(panel)),
                        child: TapRegion(
                          groupId: this,
                          child: PanelFrame(
                            child: switch (panel) {
                              ToolPanel.options => ToolOptionsPanel(settings: _settings),
                              ToolPanel.more => MoreToolsPanel(
                                drawing: _drawing,
                                onClose: _closePanel,
                                onInsertPage: widget.onInsertPage,
                              ),
                            },
                          ),
                        ),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tray(BuildContext context, double radius, Widget content) {
    final c = context.colors;
    return TapRegion(
      groupId: this,
      onTapOutside: (_) {
        // Clicks in a dialog or menu opened from the bar are not outside.
        if (ModalRoute.of(context)?.isCurrent ?? true) _closePanel();
      },
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          _TrayDragRecognizer: GestureRecognizerFactoryWithHandlers<_TrayDragRecognizer>(
            _TrayDragRecognizer.new,
            (r) => r
              ..onStart = _dragStart
              ..onUpdate = ((d) => setState(() => _drag = _local(d.globalPosition)))
              ..onEnd = ((_) => _dragEnd())
              ..onCancel = _dragEnd,
          ),
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.surfaceRaised,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: const [
              BoxShadow(color: Color(0x24000000), spreadRadius: 0.5),
              BoxShadow(color: Color(0x29000000), blurRadius: 30, offset: Offset(0, 10)),
              BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 2)),
            ],
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: content),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final shrunk = _isShrunk;
    final dock = _layout.dock;
    final size = dock.isVertical
        ? const Size(ToolbarLayout.thickness, ToolbarLayout.length)
        : const Size(ToolbarLayout.length, ToolbarLayout.thickness);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: shrunk,
          child: IgnorePointer(
            ignoring: shrunk,
            child: AnimatedOpacity(
              opacity: shrunk ? 0 : 1,
              duration: _timed(shrunk ? 90 : 260),
              curve: Curves.easeIn,
              child: OverflowBox(
                minWidth: size.width,
                maxWidth: size.width,
                minHeight: size.height,
                maxHeight: size.height,
                child: FadeTransition(
                  opacity: _rounding ? _roundingFade : kAlwaysCompleteAnimation,
                  child: Transform.scale(scale: _layout.scaleOn(dock), child: _bar(context, dock)),
                ),
              ),
            ),
          ),
        ),
        if (shrunk) _shrunkButton(context),
      ],
    );
  }

  static const _pad = 14.0, _toolWidth = 38.0, _buttons = 72.0, _colorSlot = 32.0;
  static const _gap =
      (ToolbarLayout.length - 2 * _pad - 2 * _buttons - 7 * _toolWidth - 4 * _colorSlot) / 3; // between the groups

  /// Where along the bar a pop-up belongs, from the bar's middle.
  double _anchor(ToolPanel panel) {
    final art = ToolArt.of(_settings.tool);
    final at = panel == ToolPanel.options && art != null
        ? _pad + _buttons + _gap + (art.index + 0.5) * _toolWidth
        : ToolbarLayout.length - _pad - _buttons * 0.75;
    return (at - ToolbarLayout.length / 2) * _layout.scaleOn(_layout.dock);
  }

  Widget _bar(BuildContext context, ToolbarDock dock) {
    final axis = dock.isVertical ? Axis.vertical : Axis.horizontal;
    final history = _drawing.history;
    final tool = _settings.tool;
    final hidden = MoreToolsPanel.tools.contains(tool);
    Widget group(List<Widget> children) => Flex(direction: axis, mainAxisSize: MainAxisSize.min, children: children);
    return Padding(
      padding: dock.isVertical
          ? const EdgeInsets.symmetric(vertical: _pad)
          : const EdgeInsets.symmetric(horizontal: _pad),
      child: Flex(
        direction: axis,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          group([
            _RoundButton(icon: Icons.undo, tooltip: 'Undo', onPressed: history.canUndo ? _drawing.undo : null),
            _RoundButton(icon: Icons.redo, tooltip: 'Redo', onPressed: history.canRedo ? _drawing.redo : null),
          ]),
          group([for (final art in ToolArt.values) _tool(art, dock)]),
          _colors(context, dock),
          group([
            _RoundButton(
              icon: hidden ? toolIcon(tool) : Icons.more_horiz,
              tooltip: 'More tools',
              selected: hidden || _panel == ToolPanel.more,
              onPressed: () => setState(() => _panel = _panel == ToolPanel.more ? null : ToolPanel.more),
            ),
            _RoundButton(
              icon: switch (dock) {
                ToolbarDock.bottom => Icons.keyboard_arrow_down,
                ToolbarDock.top => Icons.keyboard_arrow_up,
                ToolbarDock.left => Icons.keyboard_arrow_left,
                ToolbarDock.right => Icons.keyboard_arrow_right,
              },
              tooltip: 'Shrink toolbar',
              onPressed: () => _settings.shrinkToolbar(),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _tool(ToolArt art, ToolbarDock dock) {
    final kind = ToolKind.values.where((t) => ToolArt.of(t) == art).firstOrNull;
    final selected = kind == null ? _drawing.ruler != null : _settings.tool == kind;
    return _ArtButton(
      art: art,
      color: _colorOf(art),
      dock: dock,
      selected: selected,
      duration: _timed(340),
      tooltip: kind != null ? '${kind.label}  (${kind.shortcut})' : (selected ? 'Hide ruler  (U)' : 'Show ruler  (U)'),
      onTap: kind == null ? widget.onToggleRuler : () => _pick(kind),
    );
  }

  /// Two rows of four in a space that stays the same for every tool.
  Widget _colors(BuildContext context, ToolbarDock dock) {
    final s = _settings;
    final ink = s.tool.strokeTool ?? (s.tool == ToolKind.shape ? StrokeTool.pen : null);
    final List<Widget> slots;
    if (s.tool == ToolKind.laser) {
      slots = [
        for (final color in ToolSettings.laserPalette)
          ColorSwatchButton(color: color, selected: s.laserColor == color, onTap: () => s.laserColor = color),
      ];
    } else {
      final text = s.tool == ToolKind.text;
      final usable = ink != null || text;
      final int? current = text
          ? _drawing.editing?.item.color ?? s.textColor
          : (ink == null ? null : s.config(ink).color);
      void pick(int color) => text ? _drawing.setTextStyle(color: color) : s.setColor(ink!, color);
      final all = ink == StrokeTool.highlighter ? ToolSettings.highlighterPalette : ToolSettings.inkPalette;
      final custom = s.customColors.where((c) => !all.contains(c)).take(3).toList();
      final shown = all.take(7 - custom.length).toList();
      slots = [
        for (final color in shown)
          ColorSwatchButton(color: color, selected: usable && current == color, onTap: () => pick(color)),
        for (final color in custom)
          ContextMenuRegion(
            entries: () => [
              MenuEntry(
                'Remove Colour',
                icon: Icons.remove_circle_outline,
                onSelected: () => s.removeCustomColor(color),
              ),
            ],
            child: ColorSwatchButton(color: color, selected: usable && current == color, onTap: () => pick(color)),
          ),
        MoreColorsButton(
          // A colour in use but not on the bar shows in the button.
          current: current == null || shown.contains(current) || custom.contains(current) ? null : current,
          onPressed: () async {
            final picked = await showColorChooser(context, settings: s, palette: all, current: current!);
            if (picked != null) pick(picked);
          },
        ),
      ];
      if (!usable) return _colorGrid(dock, slots, enabled: false);
    }
    return _colorGrid(dock, slots);
  }

  Widget _colorGrid(ToolbarDock dock, List<Widget> slots, {bool enabled = true}) {
    final along = dock.isVertical ? Axis.vertical : Axis.horizontal;
    final across = dock.isVertical ? Axis.horizontal : Axis.vertical;
    return IgnorePointer(
      ignoring: !enabled,
      child: AnimatedOpacity(
        opacity: enabled ? 1 : 0.28,
        duration: _timed(200),
        child: Flex(
          direction: across,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < slots.length; i += 4)
              Flex(direction: along, mainAxisSize: MainAxisSize.min, children: slots.skip(i).take(4).toList()),
          ],
        ),
      ),
    );
  }

  Widget _shrunkButton(BuildContext context) {
    final tool = _settings.tool;
    final art = ToolArt.of(tool);
    return Tooltip(
      message: 'Open toolbar',
      child: Semantics(
        button: true,
        label: 'Open toolbar, ${tool.label} in use',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _settings.openToolbar(),
          child: AnimatedSwitcher(
            duration: _timed(300),
            switchInCurve: Curves.easeOutBack,
            switchOutCurve: Curves.easeIn,
            // The old tool drops out of the button as the new one rises.
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(animation),
              child: child,
            ),
            child: SizedBox.expand(
              key: ValueKey(tool),
              child: art == null
                  ? Icon(toolIcon(tool), size: 24, color: context.colors.textPrimary)
                  : AnimatedToolArt(art: art, color: _colorOf(art), lift: 15, duration: _timed(200)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tool on the bar: rises when it is picked, by click or shortcut.
class _ArtButton extends StatefulWidget {
  const _ArtButton({
    required this.art,
    required this.color,
    required this.dock,
    required this.selected,
    required this.duration,
    required this.tooltip,
    required this.onTap,
  });

  final ToolArt art;
  final Color color;
  final ToolbarDock dock;
  final bool selected;
  final Duration duration;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_ArtButton> createState() => _ArtButtonState();
}

class _ArtButtonState extends State<_ArtButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.tooltip,
    child: Semantics(
      button: true,
      selected: widget.selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.dock.isVertical ? ToolbarLayout.thickness : _EditorToolbarState._toolWidth,
            height: widget.dock.isVertical ? _EditorToolbarState._toolWidth : ToolbarLayout.thickness,
            child: RepaintBoundary(
              child: AnimatedToolArt(
                art: widget.art,
                color: widget.color,
                dock: widget.dock,
                lift: widget.selected ? 8 : (_hover ? 20 : 24),
                duration: widget.duration,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onPressed, this.selected = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => ToolButton(
    icon: icon,
    tooltip: tooltip,
    onPressed: onPressed,
    selected: selected,
    size: 36,
    iconSize: 20,
    radius: 18,
    color: context.colors.textPrimary,
  );
}

/// Shows where the bar will go when it is let go.
class _DropOutline extends StatelessWidget {
  const _DropOutline();

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _DropOutlinePainter(context.colors.accent));
}

class _DropOutlinePainter extends CustomPainter {
  const _DropOutlinePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(math.min(26, size.shortestSide / 2))));
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.08));
    final line = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 6), line);
      }
    }
  }

  @override
  bool shouldRepaint(_DropOutlinePainter old) => old.color != color;
}

/// On the page side of the bar, level with the tool it belongs to.
class _PanelPosition extends SingleChildLayoutDelegate {
  const _PanelPosition({required this.layout, required this.anchor});
  final ToolbarLayout layout;
  final double anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    const edge = 12.0, gap = 12.0;
    final bar = layout.rect;
    double along(double at, double extent, double room) =>
        (at + anchor - extent / 2).clamp(edge, math.max(edge, room - extent - edge));
    return switch (layout.dock) {
      ToolbarDock.bottom => Offset(along(bar.center.dx, child.width, size.width), bar.top - gap - child.height),
      ToolbarDock.top => Offset(along(bar.center.dx, child.width, size.width), bar.bottom + gap),
      ToolbarDock.left => Offset(bar.right + gap, along(bar.center.dy, child.height, size.height)),
      ToolbarDock.right => Offset(bar.left - gap - child.width, along(bar.center.dy, child.height, size.height)),
    };
  }

  @override
  bool shouldRelayout(_PanelPosition old) => old.layout != layout || old.anchor != anchor;
}

/// Drags the bar only after a clear movement, so that a slightly shaky
/// click on a tool still picks it.
class _TrayDragRecognizer extends PanGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved.abs() > 8;
}
