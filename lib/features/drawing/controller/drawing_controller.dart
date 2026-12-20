import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show TextSelection;

import '../../../core/utils/ids.dart';
import '../geometry/hit_test.dart';
import '../geometry/input_smoother.dart';
import '../geometry/shape_builder.dart';
import '../geometry/shape_recognizer.dart';
import '../history/ink_edit.dart';
import '../history/undo_history.dart';
import '../model/page_ink.dart';
import '../model/image_crop.dart';
import '../model/page_item.dart';
import '../model/ruler.dart';
import '../model/stroke.dart';
import '../tools/tool_settings.dart';
import 'laser_trail.dart';

/// Where the drawing engine reads and reports ink. Implemented by the host
/// (the notebook editor); the engine knows nothing about documents or files.
abstract interface class InkStore {
  /// Loaded ink for a page, or null if it is not loaded.
  PageInk? inkFor(String pageId);

  /// Called after any change to a page's ink (for autosave).
  void inkChanged(String pageId);
}

/// A straight highlight band: from [start] to [end] with [height] thickness.
typedef HighlightBand = ({Offset start, Offset end, double height});

/// Optional hook that snaps a freehand highlight to text lines (PDF pages).
typedef HighlightSnapper = Future<List<HighlightBand>?> Function(String pageId, List<Offset> points);

/// Current selection on one page.
@immutable
class InkSelection {
  const InkSelection(this.pageId, this.ids, this.bounds, [this.itemIds = const {}]);
  final String pageId;

  /// Selected strokes.
  final Set<String> ids;
  final Rect bounds;

  /// Selected images and text boxes.
  final Set<String> itemIds;

  int get count => ids.length + itemIds.length;

  /// Exactly one item and no ink: it can be resized from its corner.
  bool get isSingleItem => ids.isEmpty && itemIds.length == 1;
}

/// A text box being typed into. [item] is a working copy; nothing changes
/// on the page until editing ends.
class TextEditing {
  TextEditing({required this.pageId, required this.item, required this.isNew}) : text = item.text;
  final String pageId;
  TextItem item;
  final bool isNew;

  /// Current text, kept up to date by the editor widget.
  String text;

  /// The selection in the text, kept up to date by the editor widget.
  TextSelection selection = const TextSelection.collapsed(offset: -1);

  /// Marks for the next typed text, set by ⌘B etc. with nothing selected.
  TextMarks? typing;

  /// Bumped when the text or selection is changed here rather than by
  /// typing, so the editor widget takes them over.
  int revision = 0;

  List<TextRun> get runs => item.runs;

  bool get hasRange => selection.isValid && !selection.isCollapsed;
  int get rangeStart => selection.start.clamp(0, text.length);
  int get rangeEnd => selection.end.clamp(0, text.length);
}

/// Transient visuals of the current gesture, drawn by the live layer.
class LiveInk extends ChangeNotifier {
  String? pageId;

  /// In-progress ink stroke.
  final PointBuffer buffer = PointBuffer();
  StrokeTool? strokeTool;
  int color = 0;
  double width = 1;

  /// Shape preview points.
  Float32List? shapePoints;

  /// Lasso polygon or marquee rectangle being drawn.
  List<Offset>? lasso;
  Rect? marquee;

  /// Strokes being dragged, and the current drag offset.
  List<Stroke>? moving;
  Offset moveDelta = Offset.zero;

  /// Eraser cursor.
  Offset? eraserAt;
  double eraserRadius = 0;

  /// Items being dragged (moved by [moveDelta]) or resized.
  Set<String> movingItems = const {};
  String? resizingItem;
  Rect? resizeRect;

  /// Notified only when items are dragged or resized, so the items layer
  /// does not rebuild on every pointer move of a pen stroke.
  final ChangeNotifier itemPreview = ChangeNotifier();

  void changed() => notifyListeners();

  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void itemsChanged() => itemPreview.notifyListeners();

  @override
  void dispose() {
    itemPreview.dispose();
    super.dispose();
  }

  void clearGesture() {
    buffer.clear();
    strokeTool = null;
    shapePoints = null;
    lasso = null;
    marquee = null;
    moving = null;
    moveDelta = Offset.zero;
    final hadItems = movingItems.isNotEmpty || resizingItem != null;
    movingItems = const {};
    resizingItem = null;
    resizeRect = null;
    if (hadItems) itemsChanged();
  }
}

enum _Gesture { none, ink, shape, erase, lasso, marquee, move, laser, resize, ruler, crop }

/// Turns pointer input into [InkEdit]s and owns undo/redo.
///
/// All positions are in page coordinates. The view converts pointer
/// positions by dividing by [zoom].
class DrawingController extends ChangeNotifier {
  DrawingController({required this.store, ToolSettings? settings, this.highlightSnapper})
    : settings = settings ?? ToolSettings() {
    this.settings.addListener(_onSettingsChanged);
  }

  final InkStore store;
  final ToolSettings settings;
  final UndoHistory history = UndoHistory();
  final LiveInk live = LiveInk();

  /// Temporary laser pointer marks; never part of the page.
  final LaserTrail laser = LaserTrail();
  HighlightSnapper? highlightSnapper;

  /// Current view zoom; keeps eraser size and smoothing constant on screen.
  double zoom = 1;

  InkSelection? _selection;
  InkSelection? get selection => _selection;

  _Gesture _currentGesture = _Gesture.none;
  _Gesture get _gesture => _currentGesture;
  set _gesture(_Gesture value) {
    _currentGesture = value;
    _marking.value = switch (value) {
      _Gesture.ink || _Gesture.shape || _Gesture.erase || _Gesture.laser => true,
      _ => false,
    };
  }

  final _marking = ValueNotifier(false);

  /// True while the pen is down and writing, erasing or pointing, so the
  /// toolbar can step out of the way.
  ValueListenable<bool> get marking => _marking;

  final _smoother = InputSmoother();
  bool _usePressure = false;
  Offset? _gestureStart;
  bool _constrain = false;

  // Gesture-scoped edit tracking (erase / move).
  final Map<String, RemovedStroke> _removedOriginals = {};
  final Map<String, Stroke> _addedDuring = {};
  Map<String, int> _startIndex = const {};

  bool get isGestureActive => _gesture != _Gesture.none;

  TextEditing? _editing;

  /// The text box being typed into, if any.
  TextEditing? get editing => _editing;

  // Double-click detection for editing text with the select tool.
  Duration? _lastUpTime;
  String? _lastUpItem;
  Duration? _timeOfLastDown;

  /// Where on the resize handle the pointer went down, relative to the
  /// item's corner, so the edge follows the pointer without jumping.
  Offset _resizeGrab = Offset.zero;

  // -------------------------------------------------------------- audio

  /// Where the running recording is, if one is; ink written now is linked
  /// to that moment.
  AudioStamp? Function()? audioClock;
  AudioStamp? _strokeStamp;

  /// The earliest recording moment among the selected ink, if any of it
  /// was written while recording.
  AudioStamp? get selectionAudio {
    final sel = selection;
    if (sel == null || sel.ids.isEmpty) return null;
    final ink = store.inkFor(sel.pageId);
    if (ink == null) return null;
    AudioStamp? first;
    for (final s in ink.strokes) {
      final a = s.audio;
      if (a == null || !sel.ids.contains(s.id)) continue;
      if (first == null ||
          (a.recording == first.recording ? a.ms < first.ms : a.recording.compareTo(first.recording) < 0)) {
        first = a;
      }
    }
    return first;
  }

  // ------------------------------------------------------- hold to snap

  /// How long the pen must rest at the end of a stroke to turn it into a
  /// clean shape.
  static const holdDelay = Duration(milliseconds: 550);
  Timer? _holdTimer;
  Offset? _holdAt;
  RecognizedShape? _snapped;

  void _armHold(Offset pos) {
    _holdAt = pos;
    _holdTimer?.cancel();
    _holdTimer = Timer(holdDelay, holdNow);
  }

  /// The pen has rested: replaces the stroke being drawn with the shape it
  /// looks like, if any. Called by the hold timer (and by tests).
  void holdNow() {
    _holdTimer?.cancel();
    if (_gesture != _Gesture.ink || _snapped != null || _rulerSide != null || live.buffer.isEmpty) return;
    final data = live.buffer.toFloat32List();
    final pts = [for (var i = 0; i + 1 < data.length; i += 3) Offset(data[i], data[i + 1])];
    final shape = ShapeRecognizer.recognize(pts);
    if (shape == null) return;
    var r = Rect.fromPoints(shape.points.first, shape.points.first);
    for (final p in shape.points) {
      r = r.expandToInclude(Rect.fromLTWH(p.dx, p.dy, 0, 0));
    }
    if (r.longestSide * zoom < 16) return; // a dot or a tiny mark: leave it
    _snapped = shape;
    live
      ..shapePoints = _toPoints(shape.points)
      ..buffer.clear()
      ..changed();
  }

  static Float32List _toPoints(List<Offset> pts) {
    final out = Float32List(pts.length * 3);
    for (var i = 0; i < pts.length; i++) {
      out[i * 3] = pts[i].dx;
      out[i * 3 + 1] = pts[i].dy;
      out[i * 3 + 2] = 0.5;
    }
    return out;
  }

  // -------------------------------------------------------------- ruler

  Ruler? _ruler;

  /// The ruler on a page, if shown.
  Ruler? get ruler => _ruler;

  /// Shows the ruler across the middle of [pageId], or hides it.
  void toggleRuler(String pageId, Size pageSize) {
    _ruler = _ruler == null ? Ruler(pageId: pageId, center: Offset(pageSize.width / 2, pageSize.height / 2)) : null;
    notifyListeners();
  }

  set ruler(Ruler? value) {
    _ruler = value;
    notifyListeners();
  }

  Ruler? _rulerAtStart;
  bool _rulerRotating = false;
  int? _rulerSide;

  void _onSettingsChanged() {
    if (settings.tool != ToolKind.text) finishTextEdit();
    if (!settings.tool.selects) clearSelection();
    if (settings.tool != ToolKind.laser) laser.clear();
    live.eraserAt = null;
    live.changed();
    notifyListeners();
  }

  // ------------------------------------------------------------ pointer API

  void pointerDown(
    String pageId,
    Offset pos, {
    required PointerDeviceKind kind,
    required Duration time,
    double pressure = 0.5,
    double pressureMin = 0,
    double pressureMax = 1,
    bool shift = false,
    Size? pageSize,
  }) {
    if (_gesture != _Gesture.none) pointerCancel();
    _timeOfLastDown = time;
    _downKind = kind;
    final ink = store.inkFor(pageId);
    if (ink == null) return;
    final editing = _editing;
    if (editing != null) {
      // Clicks inside the box being edited belong to its text field.
      if (editing.pageId == pageId && editing.item.bounds.inflate(6 / zoom).contains(pos)) return;
      finishTextEdit();
    }
    _constrain = shift;
    _gestureStart = pos;
    _strokeStamp = audioClock?.call();
    live
      ..clearGesture()
      ..pageId = pageId;

    final tool = kind == PointerDeviceKind.invertedStylus ? ToolKind.eraser : settings.tool;
    final cropping = _cropping;
    if (cropping != null) {
      // Handles resize the kept part, dragging inside slides it, and a
      // click anywhere else keeps the crop.
      final handle = cropping.pageId == pageId ? cropping.handleAt(pos, 12 / zoom) : null;
      if (handle != null || (cropping.pageId == pageId && cropping.cropRect.contains(pos))) {
        _gesture = _Gesture.crop;
        _cropHandle = handle;
        _cropFrom = cropping.crop;
      } else {
        finishCrop();
      }
      return;
    }
    final r = _ruler;
    if (r != null && r.pageId == pageId && r.contains(pos)) {
      _gesture = _Gesture.ruler;
      _rulerAtStart = r;
      _rulerRotating = r.onRotateZone(pos);
      return;
    }
    switch (tool) {
      case ToolKind.pen || ToolKind.pencil || ToolKind.highlighter:
        clearSelection();
        _gesture = _Gesture.ink;
        _snapped = null;
        // Starting just outside the ruler's edge draws along it.
        _rulerSide = r != null && r.pageId == pageId ? r.edgeNear(pos, 24 / zoom) : null;
        if (_rulerSide != null) pos = r!.project(pos, _rulerSide!, settings.config(tool.strokeTool!).width / 2);
        _armHold(pos);
        final strokeTool = tool.strokeTool!;
        final config = settings.config(strokeTool);
        _usePressure =
            (kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.invertedStylus) && pressureMax > pressureMin;
        _smoother.reset(pos, time);
        live
          ..strokeTool = strokeTool
          ..color = config.ink
          ..width = config.width;
        live.buffer.add(pos.dx, pos.dy, _pressure(pos, time, pressure, pressureMin, pressureMax));
      case ToolKind.shape:
        clearSelection();
        _gesture = _Gesture.shape;
        final config = settings.config(StrokeTool.pen);
        live
          ..color = config.ink
          ..width = config.width;
      case ToolKind.eraser:
        clearSelection();
        _gesture = _Gesture.erase;
        _beginTrackedEdit(ink);
        _eraseAt(ink, pos);
      case ToolKind.laser:
        _gesture = _Gesture.laser;
        laser.start(pageId, pos);
        return; // the live ink layer has nothing to show
      case ToolKind.text:
        clearSelection();
        final hit = ink.itemAt<TextItem>(pos, slop: 4 / zoom);
        if (hit != null) {
          _startTextEdit(pageId, hit, isNew: false);
        } else {
          _startTextEdit(pageId, _newTextItem(pos, pageSize), isNew: true);
        }
        return;
      case ToolKind.select || ToolKind.lasso:
        final sel = _selection;
        final hitItem = ink.itemAt<PageItem>(pos, slop: 2 / zoom);
        if (hitItem is TextItem && _isDoubleClick(hitItem.id, time)) {
          clearSelection();
          _startTextEdit(pageId, hitItem, isNew: false);
          return;
        }
        if (sel != null && sel.pageId == pageId && sel.isSingleItem && _onResizeHandle(sel, pos)) {
          final item = ink.itemById(sel.itemIds.single)!;
          _gesture = _Gesture.resize;
          _resizeGrab = pos - item.bounds.bottomRight;
          live
            ..resizingItem = item.id
            ..resizeRect = item.bounds
            ..itemsChanged();
        } else if (sel != null && sel.pageId == pageId && sel.bounds.inflate(4 / zoom).contains(pos)) {
          _gesture = _Gesture.move;
          _beginMove(ink, sel);
        } else if (hitItem != null) {
          // Pressing on an image or text box selects it and starts a drag.
          final picked = InkSelection(pageId, const {}, hitItem.bounds, {hitItem.id});
          _selection = picked;
          notifyListeners();
          _gesture = _Gesture.move;
          _beginMove(ink, picked);
        } else {
          clearSelection();
          _gesture = tool == ToolKind.lasso ? _Gesture.lasso : _Gesture.marquee;
          if (tool == ToolKind.lasso) {
            live.lasso = [pos];
          } else {
            live.marquee = Rect.fromPoints(pos, pos);
          }
        }
    }
    live.changed();
  }

  void pointerMove(
    String pageId,
    Offset pos, {
    required Duration time,
    double pressure = 0.5,
    double pressureMin = 0,
    double pressureMax = 1,
    bool shift = false,
  }) {
    if (live.pageId != pageId) return;
    _constrain = shift;
    switch (_gesture) {
      case _Gesture.none:
        return;
      case _Gesture.ink:
        final snapped = _snapped;
        if (snapped != null) {
          // After snapping, a line's far end still follows the pen.
          if (snapped.kind == RecognizedKind.line) {
            var end = pos;
            if (_constrain) {
              final d = pos - snapped.points.first;
              final a = (math.atan2(d.dy, d.dx) / (math.pi / 4)).roundToDouble() * (math.pi / 4);
              end = snapped.points.first + Offset(math.cos(a), math.sin(a)) * d.distance;
            }
            live.shapePoints = _toPoints([snapped.points.first, end]);
            live.changed();
          }
          return;
        }
        final side = _rulerSide;
        if (side != null) pos = _ruler!.project(pos, side, live.width / 2);
        if (_holdAt == null || (pos - _holdAt!).distance * zoom > 3) _armHold(pos);
        final p = _pressure(pos, time, pressure, pressureMin, pressureMax);
        final smoothed = side != null ? pos : _smoother.add(pos);
        if (smoothed == null) return;
        live.buffer.add(smoothed.dx, smoothed.dy, p);
      case _Gesture.shape:
        live.shapePoints = ShapeBuilder.build(
          settings.shape,
          _gestureStart!,
          pos,
          constrain: _constrain,
          width: live.width,
        );
      case _Gesture.erase:
        final ink = store.inkFor(pageId);
        if (ink == null) return;
        // Sweep from the previous position so fast moves do not skip ink.
        final from = live.eraserAt ?? pos;
        final r = settings.eraserRadius / zoom;
        final steps = math.max(1, ((pos - from).distance / (r * 0.5)).ceil());
        for (var i = 1; i <= steps; i++) {
          _eraseAt(ink, Offset.lerp(from, pos, i / steps)!);
        }
      case _Gesture.lasso:
        final pts = live.lasso!;
        if ((pts.last - pos).distance * zoom >= 2) pts.add(pos);
      case _Gesture.marquee:
        live.marquee = Rect.fromPoints(_gestureStart!, pos);
      case _Gesture.move:
        live.moveDelta = pos - _gestureStart!;
        if (live.movingItems.isNotEmpty) live.itemsChanged();
      case _Gesture.resize:
        final ink = store.inkFor(pageId);
        final item = ink?.itemById(live.resizingItem ?? '');
        if (item == null) return;
        live
          ..resizeRect = _resizedRect(item, pos - _resizeGrab)
          ..itemsChanged();
      case _Gesture.laser:
        laser.add(pos);
        return;
      case _Gesture.crop:
        final c = _cropping;
        if (c == null) return;
        final h = _cropHandle;
        h != null ? c.dragHandle(h, pos) : c.pan(_cropFrom!, _gestureStart!, pos);
        notifyListeners();
        return;
      case _Gesture.ruler:
        final start = _rulerAtStart!;
        if (_rulerRotating) {
          final a0 = math.atan2((_gestureStart! - start.center).dy, (_gestureStart! - start.center).dx);
          final a1 = math.atan2((pos - start.center).dy, (pos - start.center).dx);
          _ruler = start.copyWith(angle: Ruler.snapAngle(start.angle + a1 - a0));
        } else {
          _ruler = start.copyWith(center: start.center + (pos - _gestureStart!));
        }
        notifyListeners();
        return;
    }
    live.changed();
  }

  Future<void> pointerUp(String pageId, Offset pos) async {
    if (live.pageId != pageId) return;
    final gesture = _gesture;
    _gesture = _Gesture.none;
    final ink = store.inkFor(pageId);
    switch (gesture) {
      case _Gesture.none:
        break;
      case _Gesture.ink:
        _holdTimer?.cancel();
        _holdAt = null;
        final snapped = _snapped;
        final shapePts = live.shapePoints;
        _snapped = null;
        if (snapped != null && shapePts != null && ink != null) {
          commit(
            InkEdit(
              pageId: pageId,
              added: [
                Stroke(
                  id: newId(),
                  tool: live.strokeTool!,
                  color: live.color,
                  width: live.width,
                  points: shapePts,
                  isShape: true,
                  audio: _strokeStamp,
                ),
              ],
              label: 'Shape',
            ),
          );
        } else if (ink != null) {
          if (_rulerSide != null) pos = _ruler!.project(pos, _rulerSide!, live.width / 2);
          await _finishInk(ink, pos);
        }
        _rulerSide = null;
      case _Gesture.shape:
        final pts = live.shapePoints;
        if (ink != null && pts != null && _gestureStart != null && (pos - _gestureStart!).distance * zoom > 3) {
          final stroke = Stroke(
            id: newId(),
            tool: StrokeTool.pen,
            color: live.color,
            width: live.width,
            points: pts,
            isShape: true,
            audio: _strokeStamp,
          );
          commit(InkEdit(pageId: pageId, added: [stroke], label: 'Shape'));
        }
      case _Gesture.erase:
        _finishTrackedEdit(pageId, 'Erase');
      case _Gesture.lasso:
        if (ink != null) {
          final poly = live.lasso!;
          final bounds = InkHitTest.boundsOfPoints(poly);
          _select(
            ink,
            ink.strokes.where((s) => InkHitTest.lassoSelects(s, poly, bounds)),
            ink.items.where((i) => InkHitTest.polygonContains(poly, i.bounds.center.dx, i.bounds.center.dy)),
          );
        }
      case _Gesture.marquee:
        if (ink != null) {
          final rect = live.marquee!;
          _select(
            ink,
            ink.strokes.where((s) => InkHitTest.rectSelects(s, rect)),
            ink.items.where((i) => i.bounds.overlaps(rect)),
          );
        }
      case _Gesture.move:
        if (ink != null) _finishMove(ink);
      case _Gesture.resize:
        if (ink != null) _finishResize(ink);
      case _Gesture.laser:
        laser
          ..add(pos)
          ..end();
      case _Gesture.ruler:
        _rulerAtStart = null;
      case _Gesture.crop:
        _cropHandle = null;
        _cropFrom = null;
    }
    _lastUpTime = _timeOfLastDown;
    _lastUpItem = _selection?.isSingleItem == true ? _selection!.itemIds.single : null;
    live.clearGesture();
    live.changed();
  }

  PointerDeviceKind? _downKind;

  /// A second finger landing just after the first began a stroke means a
  /// pinch or two-finger scroll, not writing: the stroke is taken back.
  /// Returns whether one was.
  bool cancelFreshTouch(Duration now, {Duration within = const Duration(milliseconds: 350)}) {
    if (_gesture == _Gesture.none || _downKind != PointerDeviceKind.touch) return false;
    final since = _timeOfLastDown;
    if (since == null || now - since > within) return false;
    pointerCancel();
    return true;
  }

  void pointerCancel() {
    _holdTimer?.cancel();
    _holdAt = null;
    _snapped = null;
    _rulerSide = null;
    final pageId = live.pageId;
    if (_gesture == _Gesture.erase && pageId != null) _finishTrackedEdit(pageId, 'Erase');
    if (_gesture == _Gesture.move && pageId != null) {
      final ink = store.inkFor(pageId);
      if (ink != null) {
        live.moveDelta = Offset.zero;
        _finishMove(ink);
      }
    }
    // A cancelled resize leaves the item as it was.
    if (_gesture == _Gesture.laser) laser.end();
    _gesture = _Gesture.none;
    live.clearGesture();
    live.changed();
  }

  /// Mouse hover: shows the eraser outline.
  /// Where the mouse last hovered over a page, in page points; null once it
  /// left the page. Pasting places things here.
  ({String pageId, Offset pos})? lastHover;

  void hover(String pageId, Offset? pos) {
    if (pos != null) {
      lastHover = (pageId: pageId, pos: pos);
    } else if (lastHover?.pageId == pageId) {
      lastHover = null;
    }
    if (settings.tool == ToolKind.laser && _gesture == _Gesture.none) {
      laser.hover(pageId, pos);
    }
    final show = settings.tool == ToolKind.eraser && pos != null;
    final next = show ? pos : null;
    if (live.eraserAt == next && live.pageId == pageId) return;
    live
      ..pageId = show ? pageId : live.pageId
      ..eraserAt = next
      ..eraserRadius = settings.eraserRadius / zoom
      ..changed();
  }

  double _pressure(Offset pos, Duration time, double raw, double min, double max) {
    if (_usePressure) return ((raw - min) / (max - min)).clamp(0.05, 1.0);
    return _smoother.simulatedPressure(pos, time);
  }

  // ------------------------------------------------------------------ ink

  Future<void> _finishInk(PageInk ink, Offset end) async {
    final buf = live.buffer;
    if (!buf.isEmpty && (buf.last - end).distance > 0.2) buf.add(end.dx, end.dy, buf.lastPressure);
    final tool = live.strokeTool!;
    final stroke = Stroke(
      id: newId(),
      tool: tool,
      color: live.color,
      width: live.width,
      points: buf.toFloat32List(),
      audio: _strokeStamp,
    );
    final snapper = highlightSnapper;
    if (tool == StrokeTool.highlighter && snapper != null && stroke.length > 1) {
      final pts = [for (var i = 0; i < stroke.length; i++) stroke.offset(i)];
      List<HighlightBand>? bands;
      try {
        bands = await snapper(ink.pageId, pts);
      } catch (_) {
        bands = null;
      }
      if (bands != null && bands.isNotEmpty) {
        commit(
          InkEdit(
            pageId: ink.pageId,
            label: 'Highlight',
            added: [
              for (final b in bands)
                Stroke(
                  id: newId(),
                  tool: StrokeTool.highlighter,
                  color: stroke.color,
                  width: b.height,
                  points: Float32List.fromList([b.start.dx, b.start.dy, 0.5, b.end.dx, b.end.dy, 0.5]),
                  audio: stroke.audio,
                ),
            ],
          ),
        );
        return;
      }
    }
    commit(InkEdit(pageId: ink.pageId, added: [stroke], label: 'Draw'));
  }

  // ---------------------------------------------------------------- erase

  void _beginTrackedEdit(PageInk ink) {
    _removedOriginals.clear();
    _addedDuring.clear();
    final list = ink.strokes;
    _startIndex = {for (var i = 0; i < list.length; i++) list[i].id: i};
  }

  void _eraseAt(PageInk ink, Offset center) {
    final r = settings.eraserRadius / zoom;
    live
      ..eraserAt = center
      ..eraserRadius = r;
    final area = Rect.fromCircle(center: center, radius: r);
    final removed = <RemovedStroke>[];
    final added = <Stroke>[];
    for (final s in ink.strokesIn(area).toList()) {
      if (settings.eraserMode == EraserMode.stroke) {
        if (!InkHitTest.hitsCircle(s, center, r)) continue;
        removed.add(RemovedStroke(0, s));
      } else {
        final pieces = InkHitTest.eraseSplit(s, center, r);
        if (pieces == null) continue;
        removed.add(RemovedStroke(0, s));
        for (final pts in pieces) {
          added.add(
            Stroke(
              id: newId(),
              tool: s.tool,
              color: s.color,
              width: s.width,
              points: pts,
              isShape: s.isShape,
              audio: s.audio,
            ),
          );
        }
      }
    }
    if (removed.isEmpty) return;
    for (final r in removed) {
      final id = r.stroke.id;
      if (_addedDuring.remove(id) == null) {
        _removedOriginals[id] = RemovedStroke(_startIndex[id] ?? 0, r.stroke);
      }
    }
    for (final s in added) {
      _addedDuring[s.id] = s;
    }
    ink.apply(InkEdit(pageId: ink.pageId, removed: removed, added: added));
    store.inkChanged(ink.pageId);
  }

  /// Records the gesture's net effect (already applied) as one undo step.
  void _finishTrackedEdit(
    String pageId,
    String label, {
    List<RemovedItem> removedItems = const [],
    List<PageItem> addedItems = const [],
  }) {
    if (_removedOriginals.isEmpty && _addedDuring.isEmpty && removedItems.isEmpty && addedItems.isEmpty) return;
    history.push(
      InkEdit(
        pageId: pageId,
        removed: _removedOriginals.values.toList(),
        added: _addedDuring.values.toList(),
        removedItems: removedItems,
        addedItems: addedItems,
        label: label,
      ),
    );
    _removedOriginals.clear();
    _addedDuring.clear();
    notifyListeners();
  }

  // ------------------------------------------------------------ selection

  void _select(PageInk ink, Iterable<Stroke> strokes, [Iterable<PageItem> items = const []]) {
    final list = strokes.toList();
    final itemList = items.toList();
    if (list.isEmpty && itemList.isEmpty) {
      clearSelection();
      return;
    }
    _selection = InkSelection(
      ink.pageId,
      {for (final s in list) s.id},
      _union(list, itemList),
      {for (final i in itemList) i.id},
    );
    notifyListeners();
  }

  void selectAll(String pageId) {
    final ink = store.inkFor(pageId);
    if (ink == null) return;
    finishTextEdit();
    if (!settings.tool.selects) settings.tool = ToolKind.select;
    _select(ink, ink.strokes, ink.items);
    live.changed();
  }

  /// Selects the given items (e.g. a just-inserted image).
  void selectItems(String pageId, Iterable<String> ids) {
    final ink = store.inkFor(pageId);
    if (ink == null) return;
    if (!settings.tool.selects) settings.tool = ToolKind.select;
    final wanted = ids.toSet();
    _select(ink, const [], ink.items.where((i) => wanted.contains(i.id)));
    live.changed();
  }

  void clearSelection() {
    if (_selection == null) return;
    _selection = null;
    notifyListeners();
    live.changed();
  }

  List<Stroke> _selectedStrokes(PageInk ink, InkSelection sel) =>
      ink.strokes.where((s) => sel.ids.contains(s.id)).toList();

  List<PageItem> _selectedItems(PageInk ink, InkSelection sel) =>
      ink.items.where((i) => sel.itemIds.contains(i.id)).toList();

  void _beginMove(PageInk ink, InkSelection sel) {
    _beginTrackedEdit(ink);
    final moving = _selectedStrokes(ink, sel);
    final removed = [for (final s in moving) RemovedStroke(_startIndex[s.id]!, s)];
    for (final r in removed) {
      _removedOriginals[r.stroke.id] = r;
    }
    // Lift the strokes off the page; the live layer draws them while
    // dragging. Items stay put and the items layer shows them offset.
    if (removed.isNotEmpty) ink.apply(InkEdit(pageId: ink.pageId, removed: removed));
    live
      ..moving = moving
      ..moveDelta = Offset.zero
      ..movingItems = sel.itemIds;
    if (sel.itemIds.isNotEmpty) live.itemsChanged();
  }

  void _finishMove(PageInk ink) {
    final moving = live.moving ?? const <Stroke>[];
    final delta = live.moveDelta;
    final sel = _selection;
    final items = sel == null ? const <PageItem>[] : _selectedItems(ink, sel);
    final placed = [for (final s in moving) delta == Offset.zero ? s : s.translated(delta)];
    var placedItems = items;
    if (delta != Offset.zero) {
      final removedItems = [for (final i in items) RemovedItem(ink.indexOfItem(i.id), i)];
      placedItems = [for (final i in items) i.translated(delta)];
      ink.apply(InkEdit(pageId: ink.pageId, added: placed, removedItems: removedItems, addedItems: placedItems));
      for (final s in placed) {
        _addedDuring[s.id] = s;
      }
      _finishTrackedEdit(ink.pageId, 'Move', removedItems: removedItems, addedItems: placedItems);
      store.inkChanged(ink.pageId);
    } else {
      // Nothing moved: put the strokes back exactly where they were.
      if (_removedOriginals.isNotEmpty) {
        ink.revert(InkEdit(pageId: ink.pageId, removed: _removedOriginals.values.toList()));
      }
      _removedOriginals.clear();
      _addedDuring.clear();
    }
    _selection = InkSelection(
      ink.pageId,
      {for (final s in placed) s.id},
      _union(placed, placedItems),
      {for (final i in placedItems) i.id},
    );
    notifyListeners();
  }

  /// Corner handle for resizing a single selected item.
  bool _onResizeHandle(InkSelection sel, Offset pos) =>
      (pos - sel.bounds.inflate(4 / zoom).bottomRight).distance <= 9 / zoom;

  /// New bounds for [item] with its bottom-right corner dragged to [pos].
  /// Images keep their proportions; text boxes only change width.
  Rect _resizedRect(PageItem item, Offset pos) {
    final r = item.bounds;
    final minSide = 12.0;
    switch (item) {
      // ⇧ does the opposite of the image's proportions lock.
      case ImageItem(:final lockAspect) when lockAspect != _constrain:
        final aspect = r.width / r.height;
        final w = math.max(minSide, math.max(pos.dx - r.left, (pos.dy - r.top) * aspect));
        return Rect.fromLTWH(r.left, r.top, w, w / aspect);
      case ImageItem():
        return Rect.fromLTRB(r.left, r.top, math.max(r.left + minSide, pos.dx), math.max(r.top + minSide, pos.dy));
      case TextItem():
        return Rect.fromLTWH(r.left, r.top, math.max(TextItem.minWidth, pos.dx - r.left), r.height);
    }
  }

  void _finishResize(PageInk ink) {
    final item = ink.itemById(live.resizingItem ?? '');
    final rect = live.resizeRect;
    if (item == null || rect == null || rect == item.bounds) return;
    final resized = item.resized(rect);
    commit(
      InkEdit(
        pageId: ink.pageId,
        removedItems: [RemovedItem(ink.indexOfItem(item.id), item)],
        addedItems: [resized],
        label: 'Resize',
      ),
    );
    _selection = InkSelection(ink.pageId, const {}, resized.bounds, {resized.id});
    notifyListeners();
  }

  void deleteSelection() {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return;
    commit(
      InkEdit(
        pageId: sel.pageId,
        removed: _removedWithIndex(ink, sel.ids),
        removedItems: _removedItemsWithIndex(ink, sel.itemIds),
        label: 'Delete',
      ),
    );
    clearSelection();
  }

  void duplicateSelection() {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return;
    const offset = Offset(16, 16);
    final copies = [for (final s in _selectedStrokes(ink, sel)) s.translated(offset).copyWith(id: newId())];
    final itemCopies = [for (final i in _selectedItems(ink, sel)) i.translated(offset).copyWithId(newId())];
    commit(InkEdit(pageId: sel.pageId, added: copies, addedItems: itemCopies, label: 'Duplicate'));
    _select(ink, copies, itemCopies);
  }

  /// Recolours selected ink and text boxes.
  void recolorSelection(int color) {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return;
    final removed = _removedWithIndex(ink, sel.ids);
    final recolored = [for (final r in removed) r.stroke.copyWith(color: InkOpacity.keeping(color, r.stroke.color))];
    final removedItems = _removedItemsWithIndex(ink, sel.itemIds).where((r) => r.item is TextItem).toList();
    final recoloredItems = [for (final r in removedItems) (r.item as TextItem).copyWith(color: color)];
    commit(
      InkEdit(
        pageId: sel.pageId,
        removed: removed,
        added: recolored,
        removedItems: removedItems,
        addedItems: recoloredItems,
        label: 'Recolor',
      ),
    );
    _select(ink, recolored, [...recoloredItems, ..._selectedItems(ink, sel).where((i) => i is! TextItem)]);
  }

  /// The selected strokes and items, in drawing order, or null without a
  /// selection.
  ({String pageId, List<Stroke> strokes, List<PageItem> items, Rect bounds})? selectedContent() {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return null;
    return (
      pageId: sel.pageId,
      strokes: _selectedStrokes(ink, sel),
      items: _selectedItems(ink, sel),
      bounds: sel.bounds,
    );
  }

  /// Adds copies of [strokes] and [items] (new ids) to [pageId], moved by
  /// [offset], as one undo step, and selects them.
  void placeCopies(String pageId, List<Stroke> strokes, List<PageItem> items, Offset offset, {String label = 'Paste'}) {
    final ink = store.inkFor(pageId);
    if (ink == null || (strokes.isEmpty && items.isEmpty)) return;
    finishTextEdit();
    final copies = [for (final s in strokes) s.translated(offset).copyWith(id: newId())];
    final itemCopies = [for (final i in items) i.translated(offset).copyWithId(newId())];
    commit(InkEdit(pageId: pageId, added: copies, addedItems: itemCopies, label: label));
    if (!settings.tool.selects) settings.tool = ToolKind.select;
    _select(ink, copies, itemCopies);
    live.changed();
  }

  /// Selected text boxes (for the text style controls).
  List<TextItem> get selectedTextItems {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return const [];
    return _selectedItems(ink, sel).whereType<TextItem>().toList();
  }

  List<RemovedStroke> _removedWithIndex(PageInk ink, Set<String> ids) {
    final list = ink.strokes;
    return [
      for (var i = 0; i < list.length; i++)
        if (ids.contains(list[i].id)) RemovedStroke(i, list[i]),
    ];
  }

  List<RemovedItem> _removedItemsWithIndex(PageInk ink, Set<String> ids) {
    final list = ink.items;
    return [
      for (var i = 0; i < list.length; i++)
        if (ids.contains(list[i].id)) RemovedItem(i, list[i]),
    ];
  }

  static Rect _union(List<Stroke> strokes, [List<PageItem> items = const []]) =>
      [...strokes.map((s) => s.bounds), ...items.map((i) => i.bounds)].reduce((a, b) => a.expandToInclude(b));

  // ------------------------------------------------------------ text boxes

  bool _isDoubleClick(String itemId, Duration time) {
    final last = _lastUpTime;
    return _lastUpItem == itemId && last != null && time - last < const Duration(milliseconds: 450);
  }

  TextItem _newTextItem(Offset at, Size? pageSize) {
    final fontSize = settings.textFontSize;
    var width = 280.0;
    var x = at.dx;
    if (pageSize != null) {
      width = math.min(width, math.max(TextItem.minWidth * 3, pageSize.width - 24));
      x = x.clamp(8.0, math.max(8.0, pageSize.width - width - 8));
    }
    return TextItem(
      id: newId(),
      // Put the first line's middle where the user clicked.
      origin: Offset(x, at.dy - fontSize * TextItem.lineHeight / 2),
      width: width,
      text: '',
      fontSize: fontSize,
      color: settings.textColor,
    );
  }

  void _startTextEdit(String pageId, TextItem item, {required bool isNew}) {
    _editing = TextEditing(pageId: pageId, item: item, isNew: isNew);
    notifyListeners();
    live.itemsChanged();
  }

  /// Starts editing [itemId] (e.g. from a double-click or Return).
  void editTextItem(String pageId, String itemId) {
    final item = store.inkFor(pageId)?.itemById(itemId);
    if (item is! TextItem) return;
    finishTextEdit();
    clearSelection();
    _startTextEdit(pageId, item, isNew: false);
  }

  void moveEditingText(Offset delta, Size pageSize) {
    final e = _editing;
    if (e == null) return;
    final item = e.item;
    final next = item.origin + delta;
    e.item = item.copyWith(
      origin: Offset(
        next.dx.clamp(0.0, math.max(0.0, pageSize.width - item.width)),
        next.dy.clamp(0.0, math.max(0.0, pageSize.height - item.height)),
      ),
    );
    notifyListeners();
  }

  void deleteEditingText() {
    final e = _editing;
    if (e == null) return;
    // Commit typing first so Undo can restore even a newly typed box.
    finishTextEdit();
    final ink = store.inkFor(e.pageId);
    if (ink == null || ink.itemById(e.item.id) == null) return;
    commit(InkEdit(pageId: e.pageId, removedItems: _removedItemsWithIndex(ink, {e.item.id}), label: 'Delete Text'));
    notifyListeners();
  }

  /// Called by the editor widget as the user types or moves the caret.
  /// Styles move with the text; typed text takes the marks before it (or
  /// those picked with nothing selected); Return continues a list.
  void updateEditingText(String text, [TextSelection? selection]) {
    final e = _editing;
    if (e == null) return;
    if (e.text == text) {
      if (selection != null && selection != e.selection) {
        e
          ..selection = selection
          ..typing = null;
        notifyListeners();
      }
      return;
    }
    var next = text;
    var sel = selection ?? TextSelection.collapsed(offset: text.length);
    var runs = RichRuns.adjust(e.runs, e.text, text, typing: e.typing);
    var revised = false;
    if (text.length == e.text.length + 1 && sel.isCollapsed) {
      final list = TextLists.continueAfterReturn(text, sel.baseOffset);
      if (list != null) {
        runs = RichRuns.adjust(runs, text, list.$1, typing: TextMarks.plain);
        next = list.$1;
        sel = TextSelection.collapsed(offset: list.$2);
        revised = true;
      }
    }
    e
      ..text = next
      ..selection = sel
      ..item = e.item.copyWith(text: next, runs: runs);
    if (revised) e.revision++;
    if (revised) notifyListeners();
  }

  /// Bold, italic, underline or strikethrough: on the selected text while
  /// typing (or the next typed text with nothing selected), else on the
  /// whole of every selected text box.
  void toggleMark(TextMark mark) {
    final e = _editing;
    if (e != null) {
      if (e.hasRange) {
        final on = !RichRuns.all(e.runs, e.text.length, e.rangeStart, e.rangeEnd, mark);
        e.item = e.item.copyWith(
          runs: RichRuns.apply(e.runs, e.text.length, e.rangeStart, e.rangeEnd, (m) => m.withMark(mark, on)),
        );
      } else {
        final current = e.typing ?? RichRuns.marksAt(e.runs, e.selection.baseOffset.clamp(0, e.text.length));
        e.typing = current.withMark(mark, !current.has(mark));
      }
      notifyListeners();
      live.itemsChanged();
      return;
    }
    _restyleSelectedText('Text Style', (t) {
      final on = !RichRuns.all(t.runs, t.text.length, 0, t.text.length, mark);
      return t.copyWith(runs: RichRuns.apply(t.runs, t.text.length, 0, t.text.length, (m) => m.withMark(mark, on)));
    });
  }

  /// Whether [mark] is on where the caret is (or across the selection).
  bool markActive(TextMark mark) {
    final e = _editing;
    if (e == null) {
      final sel = _selection;
      final ink = sel == null ? null : store.inkFor(sel.pageId);
      if (sel == null || ink == null) return false;
      final texts = _selectedItems(ink, sel).whereType<TextItem>().toList();
      return texts.isNotEmpty && texts.every((t) => RichRuns.all(t.runs, t.text.length, 0, t.text.length, mark));
    }
    if (e.hasRange) return RichRuns.all(e.runs, e.text.length, e.rangeStart, e.rangeEnd, mark);
    return (e.typing ?? RichRuns.marksAt(e.runs, e.selection.baseOffset.clamp(0, e.text.length))).has(mark);
  }

  /// Turns the lines being edited into a bulleted or numbered list, or
  /// back into plain lines.
  void toggleList({required bool numbered}) {
    final e = _editing;
    if (e == null) return;
    final start = e.selection.isValid ? e.rangeStart : e.text.length;
    final end = e.selection.isValid ? e.rangeEnd : e.text.length;
    final (text, runs, s, t) = TextLists.toggle(e.text, e.runs, start, end, numbered: numbered);
    e
      ..text = text
      ..selection = TextSelection(baseOffset: s, extentOffset: t)
      ..item = e.item.copyWith(text: text, runs: runs)
      ..revision += 1;
    notifyListeners();
    live.itemsChanged();
  }

  void _restyleSelectedText(String label, TextItem Function(TextItem) change) {
    final sel = _selection;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || ink == null) return;
    final removedItems = _removedItemsWithIndex(ink, sel.itemIds).where((r) => r.item is TextItem).toList();
    if (removedItems.isEmpty) return;
    final restyled = [for (final r in removedItems) change(r.item as TextItem)];
    commit(InkEdit(pageId: sel.pageId, removedItems: removedItems, addedItems: restyled, label: label));
    _select(ink, _selectedStrokes(ink, sel), [...restyled, ..._selectedItems(ink, sel).where((i) => i is! TextItem)]);
  }

  /// Ends editing and records the result: a new box is added, a changed box
  /// replaced, an emptied box deleted. Safe to call when not editing.
  void finishTextEdit() {
    final e = _editing;
    if (e == null) return;
    _editing = null;
    final ink = store.inkFor(e.pageId);
    final text = e.text.trimRight();
    if (ink != null) {
      final original = ink.itemById(e.item.id);
      final result = e.item.copyWith(text: text, runs: e.runs);
      if (original == null) {
        if (text.trim().isNotEmpty) {
          commit(InkEdit(pageId: e.pageId, addedItems: [result], label: 'Add Text'));
        }
      } else if (text.trim().isEmpty) {
        commit(
          InkEdit(
            pageId: e.pageId,
            removedItems: [RemovedItem(ink.indexOfItem(original.id), original)],
            label: 'Delete Text',
          ),
        );
      } else if (original is! TextItem || !_sameText(original, result)) {
        commit(
          InkEdit(
            pageId: e.pageId,
            removedItems: [RemovedItem(ink.indexOfItem(original.id), original)],
            addedItems: [result],
            label: 'Edit Text',
          ),
        );
      }
    }
    notifyListeners();
    live.itemsChanged();
  }

  static bool _sameText(TextItem a, TextItem b) =>
      a.text == b.text &&
      a.fontSize == b.fontSize &&
      a.color == b.color &&
      a.width == b.width &&
      a.origin == b.origin &&
      listEquals(a.runs, b.runs);

  /// Applies a text size or colour to the box being edited, or else to the
  /// selected text boxes, and remembers it for new boxes.
  /// While typing with text selected, a colour applies to that text only.
  void setTextStyle({double? fontSize, int? color}) {
    final e = _editing;
    if (e != null && color != null && fontSize == null && e.hasRange) {
      e.item = e.item.copyWith(
        runs: RichRuns.apply(
          e.runs,
          e.text.length,
          e.rangeStart,
          e.rangeEnd,
          (m) => m.copyWith(color: () => color == e.item.color ? null : color),
        ),
      );
      notifyListeners();
      live.itemsChanged();
      return;
    }
    if (fontSize != null) settings.textFontSize = fontSize;
    if (color != null) settings.textColor = color;
    if (e != null) {
      e.item = e.item.copyWith(fontSize: fontSize, color: color);
      notifyListeners();
      live.itemsChanged();
      return;
    }
    // A box colour replaces the colours picked for parts of it.
    _restyleSelectedText(
      'Text Style',
      (t) => t.copyWith(
        fontSize: fontSize,
        color: color,
        runs: color == null
            ? null
            : RichRuns.apply(t.runs, t.text.length, 0, t.text.length, (m) => m.copyWith(color: () => null)),
      ),
    );
  }

  // -------------------------------------------------------------- images

  /// The one image selected, if exactly one item (an image) is selected.
  ImageItem? get selectedImage {
    final sel = _selection;
    if (sel == null || !sel.isSingleItem) return null;
    final item = store.inkFor(sel.pageId)?.itemById(sel.itemIds.single);
    return item is ImageItem ? item : null;
  }

  void _replaceSelectedImage(ImageItem Function(ImageItem) change, String label) {
    final sel = _selection;
    final image = selectedImage;
    final ink = sel == null ? null : store.inkFor(sel.pageId);
    if (sel == null || image == null || ink == null) return;
    final next = change(image);
    commit(
      InkEdit(
        pageId: sel.pageId,
        removedItems: [RemovedItem(ink.indexOfItem(image.id), image)],
        addedItems: [next],
        label: label,
      ),
    );
    _select(ink, const [], [next]);
  }

  /// Turns the selected image a quarter clockwise (1) or anticlockwise (−1).
  void rotateSelectedImage(int turns) => _replaceSelectedImage((i) => i.rotated(turns), 'Rotate Image');

  /// Whether resizing the selected image keeps its proportions.
  void setImageAspectLock(bool locked) =>
      _replaceSelectedImage((i) => i.copyWith(lockAspect: locked), locked ? 'Lock Proportions' : 'Unlock Proportions');

  /// Puts the selected image back to its own proportions (as it was
  /// imported), keeping its width and crop.
  void restoreImageProportions(Size pictureSize) => _replaceSelectedImage((i) {
    final shown = Size(pictureSize.width * i.crop.width, pictureSize.height * i.crop.height);
    final turned = i.quarterTurns.isOdd ? Size(shown.height, shown.width) : shown;
    return i.copyWith(
      rect: Rect.fromLTWH(i.rect.left, i.rect.top, i.rect.width, i.rect.width * turned.height / turned.width),
    );
  }, 'Original Proportions');

  ImageCrop? _cropping;
  CropHandle? _cropHandle;
  Rect? _cropFrom;

  /// The image being cropped.
  ImageCrop? get cropping => _cropping;

  /// Starts cropping the selected image.
  void startCrop() {
    final sel = _selection;
    final image = selectedImage;
    if (sel == null || image == null) return;
    _cropping = ImageCrop(sel.pageId, image);
    notifyListeners();
  }

  /// The crop changed (by the crop overlay).
  void cropChanged() => notifyListeners();

  /// Shows the whole picture again (still cropping).
  void resetCrop() {
    _cropping?.crop = ImageItem.fullCrop;
    notifyListeners();
  }

  void cancelCrop() {
    _cropping = null;
    notifyListeners();
  }

  /// Keeps the chosen part, as one undo step.
  void finishCrop() {
    final c = _cropping;
    if (c == null) return;
    _cropping = null;
    c.tidy();
    final ink = store.inkFor(c.pageId);
    if (ink == null || ink.itemById(c.original.id) == null || c.crop == c.original.crop) {
      notifyListeners();
      return;
    }
    final next = c.result;
    commit(
      InkEdit(
        pageId: c.pageId,
        removedItems: [RemovedItem(ink.indexOfItem(c.original.id), c.original)],
        addedItems: [next],
        label: 'Crop Image',
      ),
    );
    _select(ink, const [], [next]);
  }

  /// Links the text box [itemId] to the page [target] (null unlinks), as
  /// an undoable step.
  void setLink(String pageId, String itemId, String? target) {
    finishTextEdit();
    final ink = store.inkFor(pageId);
    final item = ink?.itemById(itemId);
    if (ink == null || item is! TextItem || item.link == target) return;
    final linked = item.withLink(target);
    commit(
      InkEdit(
        pageId: pageId,
        removedItems: [RemovedItem(ink.indexOfItem(itemId), item)],
        addedItems: [linked],
        label: target == null ? 'Remove Link' : 'Link',
      ),
    );
    final sel = _selection;
    if (sel != null && sel.pageId == pageId) {
      _select(ink, _selectedStrokes(ink, sel), _selectedItems(ink, sel));
    }
  }

  // -------------------------------------------------------------- history

  /// Applies [edit] to its page and records it for undo.
  void commit(InkEdit edit) {
    if (edit.isEmpty) return;
    final ink = store.inkFor(edit.pageId);
    if (ink == null) return;
    ink.apply(edit);
    history.push(edit);
    store.inkChanged(edit.pageId);
  }

  void undo() {
    if (isGestureActive) return;
    finishTextEdit();
    final edit = history.popUndo();
    if (edit == null) return;
    clearSelection();
    final ink = store.inkFor(edit.pageId);
    if (ink == null) return;
    ink.revert(edit);
    store.inkChanged(edit.pageId);
  }

  void redo() {
    if (isGestureActive) return;
    finishTextEdit();
    final edit = history.popRedo();
    if (edit == null) return;
    clearSelection();
    final ink = store.inkFor(edit.pageId);
    if (ink == null) return;
    ink.apply(edit);
    store.inkChanged(edit.pageId);
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    settings.removeListener(_onSettingsChanged);
    history.dispose();
    live.dispose();
    laser.dispose();
    _marking.dispose();
    super.dispose();
  }
}
