import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/errors/app_exception.dart';
import '../../../core/models/page_spec.dart';
import '../../../core/services/clipboard_service.dart';
import '../../drawing/controller/drawing_controller.dart';
import '../../drawing/model/page_item.dart';
import '../../drawing/render/ink_painter.dart';
import '../../drawing/render/ink_tile_cache.dart';
import '../../drawing/render/laser_painter.dart';
import '../../drawing/render/live_ink_painter.dart';
import '../../drawing/render/paper_painter.dart';
import '../../drawing/render/ruler_painter.dart';
import '../../drawing/tools/tool_settings.dart';
import '../application/notebook_session.dart';
import '../../../shared/widgets/dialogs.dart';
import 'page_items_layer.dart';
import 'pdf_page_layer.dart';

/// One page in the editor: background, committed ink and live ink layers,
/// each isolated in its own repaint boundary, plus pointer routing to the
/// drawing engine.
class PageCanvas extends StatefulWidget {
  const PageCanvas({
    super.key,
    required this.session,
    required this.spec,
    required this.zoom,
    required this.stylusOnly,
    required this.focusNode,
    this.onFollowLink,
  });

  /// Called with a page id when a linked text box is ⌘-clicked.
  final void Function(String pageId)? onFollowLink;

  final NotebookSession session;
  final PageSpec spec;
  final double zoom;
  final bool stylusOnly;
  final FocusNode focusNode;

  @override
  State<PageCanvas> createState() => _PageCanvasState();
}

class _PageCanvasState extends State<PageCanvas> {
  final _picture = InkPictureCache();
  final _tilesChanged = ValueNotifier(0);
  late final _tiles = InkTileCache(onInvalidated: () => _tilesChanged.value++);
  int? _activePointer;

  DrawingController get _drawing => widget.session.drawing;
  String get _pageId => widget.spec.id;

  @override
  void dispose() {
    _picture.dispose();
    _tiles.dispose();
    _tilesChanged.dispose();
    super.dispose();
  }

  /// The part of this page inside the editor's viewport, in page points.
  /// Called while painting, after layout.
  Rect _visiblePageArea() {
    final spec = widget.spec;
    final whole = Rect.fromLTWH(0, 0, spec.width, spec.height);
    final box = context.findRenderObject();
    final viewport = (Scrollable.maybeOf(context, axis: Axis.horizontal) ?? Scrollable.maybeOf(context))?.context
        .findRenderObject();
    if (box is! RenderBox || viewport is! RenderBox || !box.attached || !viewport.attached) return whole;
    final toViewport = box.getTransformTo(viewport);
    if (toViewport.invert() == 0) return whole;
    final local = MatrixUtils.transformRect(toViewport, Offset.zero & viewport.size).intersect(Offset.zero & box.size);
    if (local.isEmpty) return Rect.zero;
    final z = widget.zoom;
    return Rect.fromLTRB(local.left / z, local.top / z, local.right / z, local.bottom / z);
  }

  bool _accepts(PointerDownEvent e) {
    if (_activePointer != null) return false;
    final tool = _drawing.settings.tool;
    final inkTool = tool.marks;
    return switch (e.kind) {
      PointerDeviceKind.mouse => e.buttons == kPrimaryMouseButton && !(widget.stylusOnly && inkTool),
      PointerDeviceKind.touch => !(widget.stylusOnly && inkTool),
      PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
      _ => false,
    };
  }

  Offset _toPage(Offset local) => local / widget.zoom;

  void _down(PointerDownEvent e) {
    if (widget.session.inkFor(_pageId) == null || !_accepts(e)) return;
    final editing = _drawing.editing;
    // Clicks in the text box being typed into belong to its text field.
    if (editing != null &&
        editing.pageId == _pageId &&
        editing.item.bounds.inflate(6 / widget.zoom).contains(_toPage(e.localPosition))) {
      return;
    }
    // ⌘-click (Ctrl elsewhere) follows a text box's page link, with any tool.
    final keys = HardwareKeyboard.instance;
    if ((Platform.isMacOS || Platform.isIOS ? keys.isMetaPressed : keys.isControlPressed) &&
        widget.onFollowLink != null) {
      final hit = widget.session.inkFor(_pageId)!.itemAt<TextItem>(_toPage(e.localPosition), slop: 4 / widget.zoom);
      final target = hit?.link;
      if (target != null && widget.session.indexOfPage(target) >= 0) {
        widget.onFollowLink!(target);
        return;
      }
    }
    _activePointer = e.pointer;
    widget.focusNode.requestFocus();
    _drawing
      ..zoom = widget.zoom
      ..pointerDown(
        _pageId,
        _toPage(e.localPosition),
        kind: e.kind,
        time: e.timeStamp,
        pressure: e.pressure,
        pressureMin: e.pressureMin,
        pressureMax: e.pressureMax,
        shift: HardwareKeyboard.instance.isShiftPressed,
        pageSize: Size(widget.spec.width, widget.spec.height),
      );
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _activePointer) return;
    _drawing.pointerMove(
      _pageId,
      _toPage(e.localPosition),
      time: e.timeStamp,
      pressure: e.pressure,
      pressureMin: e.pressureMin,
      pressureMax: e.pressureMax,
      shift: HardwareKeyboard.instance.isShiftPressed,
    );
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _activePointer) return;
    _activePointer = null;
    _drawing.pointerUp(_pageId, _toPage(e.localPosition));
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer != _activePointer) return;
    _activePointer = null;
    _drawing.pointerCancel();
  }

  /// True while files are dragged over this page.
  bool _dropHover = false;

  /// Places dropped image files where they were dropped.
  Future<void> _drop(DropDoneDetails details) async {
    setState(() => _dropHover = false);
    final (images, skipped) = await readDroppedImages(details.files);
    if (!mounted) return;
    final session = widget.session;
    try {
      if (images.isEmpty) {
        throw InvalidOperationException(
          skipped.isEmpty ? 'Nothing to place.' : 'Only images can be dropped onto a page (${skipped.join(', ')}).',
        );
      }
      await session.insertImages(images, pageIndex: session.indexOfPage(_pageId), at: _toPage(details.localPosition));
      widget.focusNode.requestFocus();
    } on AppException catch (e) {
      if (mounted) showError(context, e);
    } catch (e, st) {
      if (mounted) showError(context, e, st);
    }
  }

  MouseCursor _cursor() => switch (_drawing.settings.tool) {
    ToolKind.eraser || ToolKind.laser => SystemMouseCursors.none,
    ToolKind.select || ToolKind.lasso => SystemMouseCursors.basic,
    ToolKind.text => SystemMouseCursors.text,
    _ => SystemMouseCursors.precise,
  };

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final zoom = widget.zoom;
    final size = Size(spec.width * zoom, spec.height * zoom);
    final ink = widget.session.ensureInk(spec.id);
    if (ink != null && ink.length >= InkPainter.tileThreshold) {
      // A rebuild may come from a layout change that moved the page without
      // scrolling; repaint if tiles for the newly visible area are missing.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_tiles.covers(_visiblePageArea())) _tilesChanged.value++;
      });
    }
    final pdf = widget.session.pdf;
    final c = context.colors;

    final Widget background = spec.isPdf
        ? (pdf == null
              ? const ColoredBox(
                  color: Colors.white,
                  child: Center(child: Text('PDF source missing')),
                )
              : PdfPageLayer(renderer: pdf, pageIndex: spec.background.pdfPageIndex ?? 0, displayWidth: size.width))
        : CustomPaint(
            painter: PaperPainter(background: spec.background, zoom: zoom),
            size: size,
          );

    return DropTarget(
      // A dialog on top still gets native drag events; only the editor
      // in front takes drops.
      enable: ModalRoute.of(context)?.isCurrent ?? true,
      onDragEntered: (_) => setState(() => _dropHover = true),
      onDragExited: (_) => setState(() => _dropHover = false),
      onDragDone: _drop,
      child: Semantics(
        label: 'Page ${widget.session.indexOfPage(spec.id) + 1}',
        child: Container(
          width: size.width,
          height: size.height,
          decoration: const BoxDecoration(
            color: PaperColors.paper,
            boxShadow: [
              BoxShadow(color: Color(0x14000000), blurRadius: 1, spreadRadius: 0.5),
              BoxShadow(color: Color(0x12000000), blurRadius: 18, offset: Offset(0, 6)),
            ],
          ),
          child: ListenableBuilder(
            listenable: _drawing.settings,
            builder: (context, child) => MouseRegion(
              cursor: _cursor(),
              onHover: (e) => _drawing
                ..zoom = zoom
                ..hover(_pageId, _toPage(e.localPosition)),
              onExit: (_) => _drawing.hover(_pageId, null),
              child: child,
            ),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(child: background),
                  // Images and text boxes sit on the paper, under the ink.
                  if (ink != null)
                    RepaintBoundary(
                      child: PageItemsLayer(
                        ink: ink,
                        zoom: zoom,
                        assetFile: widget.session.assetFile,
                        controller: _drawing,
                      ),
                    ),
                  if (ink != null)
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: InkPainter(
                          ink: ink,
                          picture: _picture,
                          tiles: _tiles..attach(ink),
                          zoom: zoom,
                          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                          visibleArea: _visiblePageArea,
                          // Scrolling changes which tiles are needed.
                          repaint: Listenable.merge([
                            ink,
                            _tilesChanged,
                            Scrollable.maybeOf(context)?.position,
                            Scrollable.maybeOf(context, axis: Axis.horizontal)?.position,
                          ]),
                        ),
                        size: size,
                      ),
                    ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: RulerPainter(controller: _drawing, pageId: spec.id, zoom: zoom, accent: c.accent),
                      size: size,
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: LiveInkPainter(controller: _drawing, pageId: spec.id, zoom: zoom, accent: c.accent),
                      size: size,
                    ),
                  ),
                  // Its own layer: the fade animates without repainting ink.
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: LaserPainter(
                        laser: _drawing.laser,
                        settings: _drawing.settings,
                        pageId: spec.id,
                        zoom: zoom,
                      ),
                      size: size,
                    ),
                  ),
                  ImageCropOverlay(
                    controller: _drawing,
                    pageId: spec.id,
                    zoom: zoom,
                    assetFile: widget.session.assetFile,
                  ),
                  TextBoxEditor(controller: _drawing, pageId: spec.id, zoom: zoom),
                  if (_dropHover)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: 0.06),
                          border: Border.all(color: c.accent, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
