import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/render/ink_tile_cache.dart';
import 'package:papyr/features/drawing/render/stroke_painting.dart';

const _page = Size(595, 842);

Stroke _stroke(String id, Offset at, {StrokeTool tool = StrokeTool.pen, int seed = 0}) {
  final rnd = math.Random(seed);
  const n = 40;
  final pts = Float32List(n * 3);
  for (var i = 0; i < n; i++) {
    pts[i * 3] = at.dx + i * 3.0;
    pts[i * 3 + 1] = at.dy + math.sin(i / 4) * 12 + rnd.nextDouble();
    pts[i * 3 + 2] = 0.5;
  }
  return Stroke(
    id: id,
    tool: tool,
    color: tool == StrokeTool.highlighter ? 0x80FFD400 : 0xFF1D2340,
    width: 3,
    points: pts,
  );
}

PageInk _busyPage() {
  final rnd = math.Random(3);
  return PageInk('p', [
    for (var i = 0; i < 400; i++)
      _stroke(
        's$i',
        Offset(rnd.nextDouble() * 480, rnd.nextDouble() * 800),
        tool: i % 25 == 0 ? StrokeTool.highlighter : StrokeTool.pen,
        seed: i,
      ),
  ]);
}

Future<Uint8List> _pixels(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(_page.width.toInt(), _page.height.toInt());
  final data = await image.toByteData();
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<Uint8List> _tiled(InkTileCache tiles) =>
    _pixels((c) => tiles.paint(c, zoom: 1, devicePixelRatio: 1, visible: Offset.zero & _page));

Future<Uint8List> _vector(PageInk ink) => _pixels((c) => StrokePainting.paintAll(c, ink.strokes));

/// Share of pixels where any channel differs by more than [tolerance].
double _mismatch(Uint8List a, Uint8List b, {int tolerance = 48}) {
  var bad = 0;
  for (var i = 0; i < a.length; i += 4) {
    for (var c = 0; c < 4; c++) {
      if ((a[i + c] - b[i + c]).abs() > tolerance) {
        bad++;
        break;
      }
    }
  }
  return bad / (a.length / 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tiles render the same ink as vector drawing, seams included', () async {
    final ink = _busyPage();
    final tiles = InkTileCache(onInvalidated: () {})..attach(ink);
    // 595 x 842 at scale 1 spans 2 x 2 tiles of 512 px, so seams are tested.
    expect(_mismatch(await _tiled(tiles), await _vector(ink)), lessThan(0.002));
    expect(tiles.tileCount, 4);
    tiles.dispose();
  });

  test('an edit re-renders only the tiles under it', () async {
    final ink = _busyPage();
    final tiles = InkTileCache(onInvalidated: () {})..attach(ink);
    await _tiled(tiles);
    expect(tiles.tileCount, 4);

    final added = _stroke('new', const Offset(20, 20), seed: 99);
    final edit = InkEdit(pageId: 'p', added: [added]);
    ink.apply(edit);
    expect(tiles.tileCount, 3, reason: 'only the top-left tile is under the new stroke');
    expect(_mismatch(await _tiled(tiles), await _vector(ink)), lessThan(0.002));

    // Erase across a tile seam, then undo it.
    final victim = ink.strokes.firstWhere((s) => s.bounds.left < 512 && s.bounds.right > 512);
    final erase = InkEdit(pageId: 'p', removed: [RemovedStroke(ink.indexOf(victim.id), victim)]);
    ink.apply(erase);
    expect(tiles.tileCount, lessThanOrEqualTo(3));
    expect(_mismatch(await _tiled(tiles), await _vector(ink)), lessThan(0.002));
    ink.revert(erase);
    expect(_mismatch(await _tiled(tiles), await _vector(ink)), lessThan(0.002));

    // Loading new content drops everything.
    ink.replaceAll([added]);
    expect(tiles.tileCount, 0);
    expect(_mismatch(await _tiled(tiles), await _vector(ink)), lessThan(0.002));
    tiles.dispose();
  });

  test('a zoom change keeps showing old tiles, then re-renders once it settles', () async {
    final ink = _busyPage();
    var invalidated = 0;
    final tiles = InkTileCache(onInvalidated: () => invalidated++, settle: const Duration(milliseconds: 400))
      ..attach(ink);
    await _tiled(tiles);
    final before = tiles.tileCount;
    for (final zoom in [1.1, 1.2, 1.3]) {
      await _pixels((c) => tiles.paint(c, zoom: zoom, devicePixelRatio: 1, visible: Offset.zero & _page));
    }
    expect(tiles.tileCount, greaterThanOrEqualTo(before), reason: 'old tiles are reused, scaled, while zooming');
    expect(invalidated, 0);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(invalidated, 1, reason: 'one re-render after the zoom settles, not one per step');
    expect(tiles.tileCount, 0);
    tiles.dispose();
  });

  test('tiles outside the visible area are dropped', () async {
    final ink = _busyPage();
    final tiles = InkTileCache(onInvalidated: () {})..attach(ink);
    // Zoomed in 4x: the page spans 5 x 7 tiles; show a small window.
    await _pixels((c) => tiles.paint(c, zoom: 4, devicePixelRatio: 1, visible: const Rect.fromLTWH(0, 0, 100, 100)));
    expect(tiles.tileCount, 1);
    await _pixels(
      (c) => tiles.paint(c, zoom: 4, devicePixelRatio: 1, visible: const Rect.fromLTWH(260, 520, 100, 100)),
    );
    expect(tiles.tileCount, 1, reason: 'the first tile is far away and was released');
    expect(tiles.covers(const Rect.fromLTWH(260, 520, 100, 100)), isTrue);
    expect(tiles.covers(const Rect.fromLTWH(0, 0, 100, 100)), isFalse, reason: 'needs a repaint after the page moves');
    tiles.dispose();
  });
}
