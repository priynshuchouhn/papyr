import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/controller/drawing_controller.dart';
import 'package:papyr/features/drawing/history/ink_edit.dart';
import 'package:papyr/features/drawing/model/image_crop.dart';
import 'package:papyr/features/drawing/model/page_ink.dart';
import 'package:papyr/features/drawing/model/page_item.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/export/pdf_document_builder.dart';
import 'package:pdfrx/pdfrx.dart';

class _Store implements InkStore {
  final pages = {'p': PageInk('p')};
  @override
  PageInk? inkFor(String pageId) => pages[pageId];
  @override
  void inkChanged(String pageId) {}
}

void expectRect(Rect actual, Rect expected) {
  for (final (a, e) in [
    (actual.left, expected.left),
    (actual.top, expected.top),
    (actual.right, expected.right),
    (actual.bottom, expected.bottom),
  ]) {
    expect(a, closeTo(e, 0.01), reason: '$actual vs $expected');
  }
}

void main() {
  const photo = ImageItem(id: 'i', asset: 'a.png', rect: Rect.fromLTWH(100, 100, 200, 100));

  test('crop, turns and the proportions lock are saved; old files load as before', () {
    final edited = photo.copyWith(crop: const Rect.fromLTRB(0.1, 0.2, 0.9, 1), quarterTurns: 3, lockAspect: false);
    final back = PageItem.fromJson(edited.toJson())! as ImageItem;
    expect([back.crop, back.quarterTurns, back.lockAspect], [edited.crop, 3, false]);
    final old = PageItem.fromJson(photo.toJson())! as ImageItem;
    expect([old.crop, old.quarterTurns, old.lockAspect], [ImageItem.fullCrop, 0, true]);
    expect(photo.toJson().keys, isNot(contains('crop')), reason: 'nothing extra for untouched images');
  });

  test('rotating turns the box about its centre; four turns are a full circle', () {
    final once = photo.rotated(1);
    expectRect(once.rect, Rect.fromCenter(center: photo.rect.center, width: 100, height: 200));
    expect(once.unturnedSize, photo.rect.size);
    var image = photo;
    for (var i = 0; i < 4; i++) {
      image = image.rotated(1);
    }
    expect([image.rect, image.quarterTurns], [photo.rect, 0]);
    expect(photo.rotated(-1).quarterTurns, 3);
  });

  group('cropping', () {
    for (final turns in [0, 1, 2, 3]) {
      test('the picture stays put on the page, turned $turns', () {
        final image = photo.rotated(turns);
        final crop = ImageCrop('p', image);
        final before = crop.fullRect;
        // Drag the corner that is bottom-right in the picture's own frame
        // a quarter of the way in, on the page.
        final corner = crop.handlePosition((1, 1));
        final inward = crop.pageOf(const Offset(0.75, 0.75));
        crop.dragHandle((1, 1), inward);
        expect(crop.crop.right, closeTo(0.75, 1e-9));
        expect((crop.handlePosition((1, 1)) - inward).distance, lessThan(1e-6));
        expect(corner, isNot(inward));
        final cropped = crop.result;
        expect(cropped.rect.width * cropped.rect.height, closeTo(200 * 100 * 0.75 * 0.75, 0.01));
        // Cropping again shows the same picture in the same place.
        expectRect(ImageCrop('p', cropped).fullRect, before);
        // Sliding stops at the picture's edge.
        final again = ImageCrop('p', cropped);
        again.pan(again.crop, again.pageOf(const Offset(0.5, 0.5)), again.pageOf(const Offset(0.9, 0.9)));
        expect(again.crop.right, closeTo(1, 1e-9));
        expect(again.crop.width, closeTo(0.75, 1e-9));
      });
    }

    test('handles cannot cross or shrink the crop below 12 pt', () {
      final crop = ImageCrop('p', photo);
      crop.dragHandle((-1, 0), const Offset(5000, 150));
      expect(crop.cropRect.width, closeTo(ImageCrop.minSide, 0.01));
    });
  });

  group('controller', () {
    late DrawingController d;
    late _Store store;
    var clock = Duration.zero;

    setUp(() {
      store = _Store();
      d = DrawingController(store: store, settings: ToolSettings()..tool = ToolKind.select);
      d.commit(const InkEdit(pageId: 'p', addedItems: [photo]));
      d.selectAll('p');
    });

    ImageItem current() => store.pages['p']!.items.single as ImageItem;

    void drag(Offset from, Offset to, {bool shift = false}) {
      clock += const Duration(seconds: 1);
      d.pointerDown('p', from, kind: PointerDeviceKind.mouse, time: clock, shift: shift);
      for (var i = 1; i <= 5; i++) {
        d.pointerMove(
          'p',
          Offset.lerp(from, to, i / 5)!,
          time: clock + Duration(milliseconds: i * 10),
          shift: shift,
        );
      }
      d.pointerUp('p', to);
    }

    test('resizing keeps proportions when locked; ⇧ or unlocking stretches', () {
      final corner = current().rect.bottomRight;
      drag(corner, corner + const Offset(100, 0));
      expect(current().rect.size, const Size(300, 150));
      drag(current().rect.bottomRight, current().rect.bottomRight + const Offset(0, 50), shift: true);
      expect(current().rect.size, const Size(300, 200));
      d.setImageAspectLock(false);
      expect(current().lockAspect, isFalse);
      drag(current().rect.bottomRight, current().rect.bottomRight + const Offset(-100, 0));
      expect(current().rect.size, const Size(200, 200));
      d.restoreImageProportions(const Size(800, 400));
      expect(current().rect.size, const Size(200, 100));
    });

    test('crop by dragging a handle, Done keeps it as one undo step', () {
      d.startCrop();
      final c = d.cropping!;
      drag(c.handlePosition((-1, 0)), c.pageOf(const Offset(0.5, 0.5)));
      expect(store.pages['p']!.items.single, photo, reason: 'nothing changes until Done');
      d.finishCrop();
      expect(current().crop, const Rect.fromLTRB(0.5, 0, 1, 1));
      expectRect(current().rect, const Rect.fromLTWH(200, 100, 100, 100));
      expect(d.selection?.itemIds, {current().id});
      d.undo();
      expect(current(), photo);
    });

    test('a click outside keeps the crop; cancel and unchanged crops add nothing', () {
      d.startCrop();
      d.cancelCrop();
      d.startCrop();
      d.finishCrop();
      expect(d.history.canUndo, isTrue);
      d.undo();
      expect(store.pages['p']!.items, isEmpty, reason: 'only the original add was undoable');
      d.redo();
      d.selectAll('p');
      d.startCrop();
      d.cropping!.dragHandle((0, 1), d.cropping!.pageOf(const Offset(0.5, 0.6)));
      drag(const Offset(500, 500), const Offset(500, 500));
      expect(d.cropping, isNull);
      expect(current().crop.bottom, closeTo(0.6, 1e-6));
    });

    test('rotate buttons, undoable', () {
      d.rotateSelectedImage(1);
      expect(current().quarterTurns, 1);
      d.rotateSelectedImage(-1);
      d.rotateSelectedImage(-1);
      expect(current().quarterTurns, 3);
      d.undo();
      d.undo();
      expect(current().quarterTurns, 1);
    });
  });

  test('PDF export crops and turns images', () async {
    await pdfrxInitialize(tmpPath: (await Directory.systemTemp.createTemp('pdfrx')).path);
    // Left half green, right half black.
    final picture = img.Image(width: 40, height: 20);
    img.fill(picture, color: img.ColorRgb8(0, 0, 0));
    img.fillRect(picture, x1: 0, y1: 0, x2: 19, y2: 19, color: img.ColorRgb8(0, 255, 0));
    final bytes = img.encodePng(picture);
    const page = PageSpec(
      id: 'p',
      width: 600,
      height: 800,
      background: PageBackground(style: PaperStyle.blank),
    );
    // Turned clockwise: the green half ends up on top.
    const turned = ExportImage('a.png', Rect.fromLTWH(100, 100, 100, 200), quarterTurns: 1);
    // Only the green half, turned twice.
    const cropped = ExportImage(
      'a.png',
      Rect.fromLTWH(300, 100, 100, 100),
      crop: Rect.fromLTRB(0, 0, 0.5, 1),
      quarterTurns: 2,
    );
    final pdf = await PdfDocumentBuilder.build(
      [
        const ExportPage(spec: page, strokes: [], images: [turned, cropped], texts: []),
      ],
      title: 'Images',
      assets: {'a.png': bytes},
    );
    final doc = await PdfDocument.openData(pdf);
    try {
      final image = (await doc.pages.single.render(fullWidth: 600, fullHeight: 800))!;
      final px = image.pixels;
      bool green(int x, int y) {
        final i = (y * image.width + x) * 4;
        return px[i + 1] > 180 && px[i] < 80 && px[i + 2] < 80;
      }

      bool black(int x, int y) {
        final i = (y * image.width + x) * 4;
        return px[i] < 60 && px[i + 1] < 60 && px[i + 2] < 60;
      }

      expect(green(150, 140), isTrue, reason: 'turned: green on top');
      expect(black(150, 260), isTrue, reason: 'turned: black below');
      expect([green(320, 120), green(380, 180), green(350, 150)], [true, true, true], reason: 'cropped to green');
      expect(green(450, 150) || black(450, 150), isFalse, reason: 'nothing drawn outside the crop');
      image.dispose();
    } finally {
      await doc.dispose();
    }
  });
}
