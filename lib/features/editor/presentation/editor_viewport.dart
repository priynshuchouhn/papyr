import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/tokens.dart';
import '../application/notebook_session.dart';
import '../application/viewport_controller.dart';
import 'page_canvas.dart';

/// Scrollable, zoomable column of pages. Only pages near the viewport are
/// built (and therefore loaded and rendered).
class EditorViewport extends StatefulWidget {
  const EditorViewport({
    super.key,
    required this.session,
    required this.controller,
    required this.stylusOnly,
    required this.canvasFocus,
    this.inset = EdgeInsets.zero,
  });

  /// Room kept clear for the toolbar: every part of a page can be scrolled
  /// out from under it. [EdgeInsets.left] applies to both sides.
  final EdgeInsets inset;

  final NotebookSession session;
  final ViewportController controller;
  final bool stylusOnly;
  final FocusNode canvasFocus;

  @override
  State<EditorViewport> createState() => _EditorViewportState();
}

class _EditorViewportState extends State<EditorViewport> implements ViewportDelegate {
  static const _gap = 28.0;
  double get _hPad => math.max(48, widget.inset.left);
  double get _topPad => math.max(28, widget.inset.top);

  final _v = ScrollController();
  final _h = ScrollController();
  double? _zoom;
  double _pinchBase = 1;
  Size _viewport = Size.zero;
  List<double> _prefix = const [0];

  @override
  void initState() {
    super.initState();
    widget.controller.delegate = this;
    _v.addListener(_trackCurrentPage);
    _v.addListener(widget.controller.reportMove);
    _h.addListener(widget.controller.reportMove);
  }

  @override
  void didUpdateWidget(EditorViewport old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.delegate = null;
      widget.controller.delegate = this;
    }
    // The toolbar moved to or from the top: keep the page where it is,
    // unless the top of the first page is showing.
    final shift = _topPad - math.max(28, old.inset.top);
    if (shift != 0 && _v.hasClients && _v.offset > 0) {
      _v.position.correctPixels(math.max(0, _v.offset + shift));
    }
    if (old.inset != widget.inset) WidgetsBinding.instance.addPostFrameCallback((_) => _moved());
  }

  void _moved() {
    if (mounted) widget.controller.reportMove();
  }

  @override
  Rect? viewRectOf(int pageIndex, Rect rect) {
    final zoom = _zoom;
    if (zoom == null || pageIndex < 0 || pageIndex >= widget.session.pages.length || !_v.hasClients) return null;
    final contentWidth = math.max(_viewport.width, _maxPageWidth * zoom + 2 * _hPad);
    final x = (contentWidth - widget.session.pages[pageIndex].width * zoom) / 2 - (_h.hasClients ? _h.offset : 0);
    final y = _topPad + _prefix[pageIndex] - _v.offset;
    return Rect.fromLTRB(x + rect.left * zoom, y + rect.top * zoom, x + rect.right * zoom, y + rect.bottom * zoom);
  }

  @override
  void dispose() {
    if (widget.controller.delegate == this) widget.controller.delegate = null;
    _v.dispose();
    _h.dispose();
    super.dispose();
  }

  double get _maxPageWidth => widget.session.pages.map((p) => p.width).fold(0.0, math.max);

  @override
  double fitWidthZoom() {
    final available = _viewport.width - 2 * _hPad;
    if (available <= 0 || _maxPageWidth <= 0) return 1;
    return ViewportController.clampZoom(available / _maxPageWidth);
  }

  void _rebuildPrefix(double zoom) {
    final pages = widget.session.pages;
    final prefix = List<double>.filled(pages.length + 1, 0);
    for (var i = 0; i < pages.length; i++) {
      prefix[i + 1] = prefix[i] + pages[i].height * zoom + _gap;
    }
    _prefix = prefix;
  }

  void _trackCurrentPage() {
    if (!_v.hasClients) return;
    final probe = _v.offset + _viewport.height * 0.35 - _topPad;
    var lo = 0, hi = _prefix.length - 2;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_prefix[mid] <= probe) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    widget.controller.reportCurrentPage(lo.clamp(0, math.max(0, widget.session.pages.length - 1)));
  }

  @override
  bool applyZoom(double zoom, {Offset? focal}) {
    final old = _zoom ?? zoom;
    final next = ViewportController.clampZoom(zoom);
    if ((next - old).abs() < 1e-4) return false;
    final f = focal ?? Offset(_viewport.width / 2, _viewport.height / 2);
    final r = next / old;

    final oldContentW = math.max(_viewport.width, _maxPageWidth * old + 2 * _hPad);
    final newContentW = math.max(_viewport.width, _maxPageWidth * next + 2 * _hPad);
    final hOffset = _h.hasClients ? _h.offset : 0.0;
    final contentX = hOffset + f.dx - oldContentW / 2;
    final newH = newContentW / 2 + contentX * r - f.dx;

    final vOffset = _v.hasClients ? _v.offset : 0.0;
    final docY = vOffset + f.dy - _topPad;
    final newV = docY * r - f.dy + _topPad;

    setState(() => _zoom = next);
    _rebuildPrefix(next);
    widget.controller.reportZoom(next);
    widget.session.drawing.zoom = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_h.hasClients) _h.jumpTo(newH.clamp(0.0, _h.position.maxScrollExtent));
      if (_v.hasClients) _v.jumpTo(newV.clamp(0.0, _v.position.maxScrollExtent));
      _moved();
    });
    return true;
  }

  // ------------------------------------------------------- touch gestures

  /// Fingers on the screen, for two-finger pinch (zoom) and, when fingers
  /// also write, two-finger scrolling.
  final _touches = <int, Offset>{};
  double? _pinchDistance;
  double _pinchZoom = 1;
  Offset? _lastFocal;

  void _touchDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 2) {
      widget.session.drawing.cancelFreshTouch(e.timeStamp);
      _startPinch();
    }
  }

  void _touchMove(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    _touches[e.pointer] = e.localPosition;
    if (_touches.length < 2 || _pinchDistance == null) return;
    final (a, b) = (_touches.values.first, _touches.values.elementAt(1));
    final focal = (a + b) / 2;
    final scale = (a - b).distance / _pinchDistance!;
    final zoomed = (scale - 1).abs() > 0.03 && applyZoom(_pinchZoom * scale, focal: focal);
    // With Pencil-only drawing one finger already scrolls the pages; when
    // fingers write, two fingers move them.
    if (!zoomed && !widget.stylusOnly && _lastFocal != null) {
      final d = focal - _lastFocal!;
      if (_v.hasClients) _v.jumpTo((_v.offset - d.dy).clamp(0.0, _v.position.maxScrollExtent));
      if (_h.hasClients) _h.jumpTo((_h.offset - d.dx).clamp(0.0, _h.position.maxScrollExtent));
    }
    _lastFocal = focal;
  }

  void _touchUp(PointerEvent e) {
    if (_touches.remove(e.pointer) == null) return;
    if (_touches.length >= 2) {
      _startPinch();
    } else {
      _pinchDistance = null;
      _lastFocal = null;
    }
  }

  void _startPinch() {
    final (a, b) = (_touches.values.first, _touches.values.elementAt(1));
    _pinchDistance = math.max(1, (a - b).distance);
    _pinchZoom = _zoom ?? 1;
    _lastFocal = (a + b) / 2;
  }

  @override
  void showPage(int index) {
    if (!_v.hasClients) return;
    final i = index.clamp(0, widget.session.pages.length - 1);
    final target = (_prefix[i]).clamp(0.0, _v.position.maxScrollExtent);
    _v.animateTo(target, duration: Motion.normal, curve: Motion.curve);
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final keys = HardwareKeyboard.instance;
    if (!(keys.isMetaPressed || keys.isControlPressed)) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final s = e as PointerScrollEvent;
      final box = context.findRenderObject() as RenderBox?;
      final local = box?.globalToLocal(s.position);
      applyZoom((_zoom ?? 1) * math.exp(-s.scrollDelta.dy / 300), focal: local);
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final pages = session.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_viewport != constraints.biggest) WidgetsBinding.instance.addPostFrameCallback((_) => _moved());
        _viewport = constraints.biggest;
        if (_zoom == null) {
          _zoom = math.min(fitWidthZoom(), 1.6);
          session.drawing.zoom = _zoom!;
          WidgetsBinding.instance.addPostFrameCallback((_) => widget.controller.reportZoom(_zoom!));
        }
        final zoom = _zoom!;
        _rebuildPrefix(zoom);
        final contentWidth = math.max(constraints.maxWidth, _maxPageWidth * zoom + 2 * _hPad);

        return Listener(
          onPointerDown: _touchDown,
          onPointerMove: _touchMove,
          onPointerUp: _touchUp,
          onPointerCancel: _touchUp,
          onPointerPanZoomStart: (_) => _pinchBase = zoom,
          onPointerPanZoomUpdate: (e) {
            if ((e.scale - 1).abs() > 0.015) applyZoom(_pinchBase * e.scale, focal: e.localPosition);
          },
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              scrollbars: false,
              // Mouse and pen drags draw; trackpads and wheels scroll, and so
              // do fingers when only a stylus (Apple Pencil) draws.
              dragDevices: {PointerDeviceKind.trackpad, if (widget.stylusOnly) PointerDeviceKind.touch},
            ),
            child: Scrollbar(
              controller: _v,
              notificationPredicate: (n) => n.depth == 1,
              child: Scrollbar(
                controller: _h,
                child: SingleChildScrollView(
                  controller: _h,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: contentWidth,
                    height: constraints.maxHeight,
                    child: ListView.builder(
                      controller: _v,
                      padding: EdgeInsets.only(top: _topPad, bottom: 120),
                      itemCount: pages.length,
                      itemExtentBuilder: (i, _) => i < pages.length ? pages[i].height * zoom + _gap : null,
                      itemBuilder: (context, i) {
                        final spec = pages[i];
                        return Listener(
                          onPointerSignal: _onSignal,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: PageCanvas(
                              key: ValueKey(spec.id),
                              session: session,
                              spec: spec,
                              zoom: zoom,
                              stylusOnly: widget.stylusOnly,
                              focusNode: widget.canvasFocus,
                              onFollowLink: (id) => widget.controller.goToPage(session.indexOfPage(id)),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
