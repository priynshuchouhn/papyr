import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../drawing/tools/tool_settings.dart';

/// Where the toolbar is in the editor, and what that leaves for the rest.
@immutable
class ToolbarLayout {
  const ToolbarLayout({required this.area, required this.dock, required this.corner, this.safeBottom = 0});

  /// Size of the part of the editor the toolbar floats over.
  final Size area;
  final ToolbarDock dock;

  /// The corner it is shrunk into, or null while open.
  final ToolbarCorner? corner;

  /// Space at the bottom used by the system (the iPad's home indicator).
  final double safeBottom;

  /// The open bar at full size; it never changes length.
  static const length = 600.0;
  static const thickness = 72.0;

  /// The round button it shrinks into.
  static const shrunk = 64.0;
  static const margin = 14.0;

  double get _bottom => math.max(margin, safeBottom);

  /// In a window too small for it, the whole bar is drawn smaller.
  double scaleOn(ToolbarDock dock) {
    final room = (dock.isVertical ? area.height - margin - _bottom : area.width - 2 * margin);
    return (room / length).clamp(0.3, 1.0);
  }

  Rect openOn(ToolbarDock dock) {
    final k = scaleOn(dock), l = length * k, t = thickness * k;
    final size = dock.isVertical ? Size(t, l) : Size(l, t);
    final center = switch (dock) {
      ToolbarDock.bottom => Offset(area.width / 2, area.height - _bottom - t / 2),
      ToolbarDock.top => Offset(area.width / 2, margin + t / 2),
      ToolbarDock.left => Offset(margin + t / 2, area.height / 2),
      ToolbarDock.right => Offset(area.width - margin - t / 2, area.height / 2),
    };
    return Rect.fromCenter(center: center, width: size.width, height: size.height);
  }

  Rect shrunkIn(ToolbarCorner corner) => Rect.fromLTWH(
    corner.isLeft ? margin : area.width - margin - shrunk,
    corner.isTop ? margin : area.height - _bottom - shrunk,
    shrunk,
    shrunk,
  );

  Rect get rect => corner == null ? openOn(dock) : shrunkIn(corner!);

  /// The layout if the bar were let go at [at]: near a corner it shrinks,
  /// anywhere else it goes to the closest edge.
  ToolbarLayout droppedAt(Offset at) {
    const reach = 90.0;
    final left = at.dx, right = area.width - at.dx, top = at.dy, bottom = area.height - at.dy;
    if (math.min(left, right) < reach && math.min(top, bottom) < reach) {
      final corner = switch ((left < right, top < bottom)) {
        (true, true) => ToolbarCorner.topLeft,
        (false, true) => ToolbarCorner.topRight,
        (true, false) => ToolbarCorner.bottomLeft,
        (false, false) => ToolbarCorner.bottomRight,
      };
      return ToolbarLayout(area: area, dock: dock, corner: corner, safeBottom: safeBottom);
    }
    final nearest = {
      ToolbarDock.bottom: bottom,
      ToolbarDock.top: top,
      ToolbarDock.left: left,
      ToolbarDock.right: right,
    }.entries.reduce((a, b) => b.value < a.value ? b : a).key;
    return ToolbarLayout(area: area, dock: nearest, corner: null, safeBottom: safeBottom);
  }

  /// Room to leave around the pages so all of them can be reached.
  EdgeInsets get pageInset {
    if (corner != null) return EdgeInsets.zero;
    final room = margin * 2 + thickness * scaleOn(dock);
    return switch (dock) {
      ToolbarDock.bottom => EdgeInsets.zero, // pages already scroll past it
      ToolbarDock.top => EdgeInsets.only(top: room),
      ToolbarDock.left || ToolbarDock.right => EdgeInsets.symmetric(horizontal: room),
    };
  }

  /// The part of the editor the bar does not cover.
  Rect get clearArea {
    final all = (Offset.zero & area).deflate(math.min(12, area.shortestSide / 2));
    if (corner != null) return all;
    final bar = rect;
    return switch (dock) {
      ToolbarDock.bottom => Rect.fromLTRB(all.left, all.top, all.right, bar.top - 12),
      ToolbarDock.top => Rect.fromLTRB(all.left, bar.bottom + 12, all.right, all.bottom),
      ToolbarDock.left => Rect.fromLTRB(bar.right + 12, all.top, all.right, all.bottom),
      ToolbarDock.right => Rect.fromLTRB(all.left, all.top, bar.left - 12, all.bottom),
    };
  }

  static const _indicatorWidth = 170.0;

  bool get _indicatorLifted =>
      corner == null && dock == ToolbarDock.bottom && rect.right + 12 > area.width - 18 - _indicatorWidth;

  /// Distance of the page indicator from the right and bottom edges.
  ({double right, double bottom}) get pageIndicator {
    if (corner == ToolbarCorner.bottomRight) return (right: margin + shrunk + 12, bottom: _bottom + (shrunk - 34) / 2);
    if (corner == null && dock == ToolbarDock.right) return (right: area.width - rect.left + 12, bottom: 18);
    if (_indicatorLifted) return (right: 18, bottom: area.height - rect.top + 10);
    return (right: 18, bottom: 18);
  }

  /// Distance of the audio player from the bottom edge.
  double get playerBottom =>
      corner == null && dock == ToolbarDock.bottom ? area.height - rect.top + (_indicatorLifted ? 54 : 12) : 18;

  @override
  bool operator ==(Object other) =>
      other is ToolbarLayout &&
      other.area == area &&
      other.dock == dock &&
      other.corner == corner &&
      other.safeBottom == safeBottom;

  @override
  int get hashCode => Object.hash(area, dock, corner, safeBottom);
}

/// Rebuilds only when the toolbar moves (not when a colour changes).
class ToolbarLayoutBuilder extends StatefulWidget {
  const ToolbarLayoutBuilder({super.key, required this.settings, required this.builder});
  final ToolSettings settings;
  final Widget Function(BuildContext context, ToolbarLayout layout) builder;

  @override
  State<ToolbarLayoutBuilder> createState() => _ToolbarLayoutBuilderState();
}

class _ToolbarLayoutBuilderState extends State<ToolbarLayoutBuilder> {
  late ToolbarDock _dock = widget.settings.toolbarDock;
  late ToolbarCorner? _corner = widget.settings.toolbarCorner;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_changed);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final s = widget.settings;
    if (s.toolbarDock == _dock && s.toolbarCorner == _corner) return;
    setState(() {
      _dock = s.toolbarDock;
      _corner = s.toolbarCorner;
    });
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) => widget.builder(
        context,
        ToolbarLayout(area: constraints.biggest, dock: _dock, corner: _corner, safeBottom: safeBottom),
      ),
    );
  }
}
