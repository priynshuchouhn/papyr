// Profiling pass. Run on a Mac, in profile mode (AOT, like release):
//
//   flutter drive --profile -d macos \
//     --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart
//
// Results are written to build/perf/results.json. See docs/PERFORMANCE.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/services/handwriting_recognizer.dart';
import 'package:integration_test/integration_test.dart';
import 'package:papyr/app/app.dart';
import 'package:papyr/app/menu/app_commands.dart';
import 'package:papyr/app/providers.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/editor/presentation/page_canvas.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as gen;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

const _budgetUs = 16667; // one 60 Hz frame

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final results = <String, Object?>{};

  late Directory tmp;
  late ProviderContainer container;
  late AppDatabase db;

  setUpAll(() async {
    await pdfrxFlutterInitialize();
    tmp = await Directory.systemTemp.createTemp('papyr_perf');
    final paths = AppPaths(tmp);
    await paths.ensureCreated();
    db = AppDatabase.open(paths.databaseFile);
    container = ProviderContainer(
      overrides: [
        welcomeOnFirstRunProvider.overrideWithValue(false),
        appPathsProvider.overrideWithValue(paths), databaseProvider.overrideWithValue(db),
        // Background handwriting recognition would skew the frame timings.
        handwritingRecognizerProvider.overrideWithValue(const NoHandwritingRecognizer()),
      ],
    );
    results['machine'] = {
      'os': Platform.operatingSystemVersion,
      'cpus': Platform.numberOfProcessors,
      'mode': 'profile',
    };
  });

  tearDownAll(() async {
    container.dispose();
    await db.close();
    await tmp.delete(recursive: true);
  });

  void report(String key, Object? value) {
    results[key] = value;
    binding.reportData = results; // keep what we have if a later scenario fails
    debugPrint('PERF $key: $value');
    // A hidden or covered window gets throttled frames; flag it.
    if (value is Map && value['framesPerSecond'] is int && value['framesPerSecond'] as int < 40) {
      debugPrint('PERF WARNING: few frames in "$key"; was the window hidden?');
    }
  }

  Future<void> idle(WidgetTester tester, [int ms = 400]) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> launch(WidgetTester tester) async {
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const PapyrApp()));
    await idle(tester, 800);
    final view = tester.view;
    results['window'] = {
      'logicalWidth': view.physicalSize.width / view.devicePixelRatio,
      'logicalHeight': view.physicalSize.height / view.devicePixelRatio,
      'devicePixelRatio': view.devicePixelRatio,
    };
  }

  void command(AppCommand c) => container.read(commandRegistryProvider).invoke(c);

  Future<void> open(WidgetTester tester, String title) async {
    await tester.tap(find.text(title).first);
    await idle(tester, 1500);
  }

  Future<void> close(WidgetTester tester) async {
    command(AppCommand.close);
    await idle(tester, 1200);
  }

  // ------------------------------------------------------------ test data

  /// Handwriting-like strokes laid out in lines of "words".
  List<Stroke> handwriting(int count, {int seed = 1, double width = 595, double height = 842}) {
    final rnd = math.Random(seed);
    final strokes = <Stroke>[];
    var x = 40.0, y = 60.0;
    for (var i = 0; i < count; i++) {
      final n = 30 + rnd.nextInt(50);
      final pts = Float32List(n * 3);
      var px = x, py = y + rnd.nextDouble() * 6;
      final dir = rnd.nextDouble() * math.pi * 2;
      for (var j = 0; j < n; j++) {
        px += math.cos(dir + j * 0.35) * 1.4 + 0.25;
        py += math.sin(dir + j * 0.35) * 1.4;
        pts[j * 3] = px;
        pts[j * 3 + 1] = py;
        pts[j * 3 + 2] = 0.35 + rnd.nextDouble() * 0.4;
      }
      strokes.add(
        Stroke(id: 's$seed-$i', tool: StrokeTool.pen, color: 0xFF1D2340, width: 1.6 + rnd.nextDouble(), points: pts),
      );
      x += 9 + rnd.nextDouble() * 6;
      if (x > width - 50) {
        x = 40;
        y += 22;
        if (y > height - 40) y = 60 + rnd.nextDouble() * 10; // wrap: overdraw the page again
      }
    }
    return strokes;
  }

  Future<String> notebookWith(String title, List<List<Stroke>> pages) async {
    final repo = container.read(libraryRepositoryProvider);
    final store = container.read(documentStoreProvider);
    final id = await repo.createNotebook(
      title: title,
      width: 595,
      height: 842,
      background: const PageBackground(style: PaperStyle.ruled),
    );
    var manifest = await store.readManifest(id);
    final first = manifest.pages.first;
    final specs = [first, for (var i = 1; i < pages.length; i++) first.copyWith(id: '${first.id}-$i')];
    manifest = manifest.copyWith(pages: specs);
    await store.writeManifest(manifest);
    for (var i = 0; i < pages.length; i++) {
      await store.writePageJson(id, specs[i].id, InkCodec.encode(pages[i]));
    }
    await repo.recordSave(id, pageCount: specs.length);
    return id;
  }

  // ---------------------------------------------------------- measurement

  Future<Map<String, Object?>> frames(Future<void> Function() action) async {
    final timings = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    final clock = Stopwatch()..start();
    await action();
    final seconds = clock.elapsedMilliseconds / 1000;
    await Future<void>.delayed(const Duration(milliseconds: 1200)); // timings arrive in batches
    SchedulerBinding.instance.removeTimingsCallback(timings.addAll);
    // Frames are only produced when something changes, so a low rate during
    // continuous input means throttling (hidden or covered window).
    return {...summarize(timings), 'framesPerSecond': (timings.length / seconds).round()};
  }

  Future<void> drawStrokes(WidgetTester tester, {int strokes = 4, int moves = 150, double amplitude = 30}) async {
    final canvas = tester.getRect(find.byType(PageCanvas).first);
    final start = canvas.topLeft + Offset(canvas.width * 0.15, canvas.height * 0.3);
    for (var s = 0; s < strokes; s++) {
      final origin = start + Offset(0, s * 40.0);
      final g = await tester.startGesture(origin, kind: PointerDeviceKind.mouse);
      for (var i = 1; i <= moves; i++) {
        final t = i / moves;
        await g.moveTo(origin + Offset(t * canvas.width * 0.6, math.sin(t * math.pi * 6) * amplitude));
        await Future<void>.delayed(const Duration(milliseconds: 8)); // 125 Hz, a typical mouse/trackpad
      }
      await g.up();
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  /// Wheel/trackpad-style scrolling: [total] logical px down (negative: up)
  /// at about 5000 px/s. The editor only scrolls from trackpads and wheels;
  /// mouse and touch drags draw.
  Future<void> wheelScroll(WidgetTester tester, double total) async {
    final at = tester.getCenter(find.byType(Scrollable).last);
    final pointer = TestPointer(99, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(pointer.hover(at));
    const step = 40.0;
    for (var moved = 0.0; moved < total.abs(); moved += step) {
      tester.binding.handlePointerEvent(pointer.scroll(Offset(0, total.sign * step)));
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
  }

  String zoomLabel() {
    final labels = find.textContaining(RegExp(r'^\d+%$')).evaluate();
    return labels.isEmpty ? '?' : (labels.first.widget as Text).data ?? '?';
  }

  /// Saves what the first visible page shows (all layers) for a visual check.
  Future<void> snapshot(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.ancestor(of: find.byType(PageCanvas).first, matching: find.byType(RepaintBoundary)).first,
    );
    final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
    final png = await image.toByteData(format: ImageByteFormat.png);
    // The driver writes it to build/perf/<name>.png.
    final images = (results['images'] as Map<String, Object?>?) ?? <String, Object?>{};
    images[name] = base64Encode(png!.buffer.asUint8List());
    results['images'] = images;
  }

  // ------------------------------------------------------------ scenarios

  testWidgets('drawing on busy pages', (tester) async {
    await notebookWith('Empty page', [[]]);
    await notebookWith('1000 strokes', [handwriting(1000)]);
    await notebookWith('3000 strokes', [handwriting(3000)]);
    await launch(tester);

    for (final title in ['Empty page', '1000 strokes', '3000 strokes']) {
      await open(tester, title);
      report('draw: $title', await frames(() => drawStrokes(tester)));
      if (title == '3000 strokes') {
        for (var i = 0; i < 4; i++) {
          command(AppCommand.zoomIn);
        }
        await idle(tester, 800);
        report('draw: 3000 strokes, zoomed in', await frames(() => drawStrokes(tester)));
        await idle(tester, 500);
        await snapshot(tester, 'page_3000_zoomed');
        command(AppCommand.fitWidth);
        await idle(tester, 800);
        await snapshot(tester, 'page_3000_fit');
        report(
          'zoom in and out: 3000 strokes',
          await frames(() async {
            for (final c in [AppCommand.zoomIn, AppCommand.zoomIn, AppCommand.zoomOut, AppCommand.zoomOut]) {
              command(c);
              await idle(tester, 500); // lets tiles re-render at each zoom
            }
          }),
        );
        command(AppCommand.toolEraser);
        report('erase sweep: 3000 strokes', await frames(() => drawStrokes(tester, strokes: 2, amplitude: 200)));
        command(AppCommand.undo);
        command(AppCommand.toolPen);
      }
      await close(tester);
    }
  });

  testWidgets('autosave while drawing', (tester) async {
    final id = await notebookWith('Autosave', [handwriting(3000, seed: 7)]);
    final store = container.read(documentStoreProvider);
    final pageId = (await store.readManifest(id)).pages.first.id;
    final strokes = handwriting(3000, seed: 7);

    // Raw costs of the save path, on this isolate and in the background isolate.
    final sw = Stopwatch()..start();
    final encoded = InkCodec.encode(strokes);
    final encodeMs = sw.elapsedMicroseconds / 1000;
    sw.reset();
    await store.writePageJson(id, pageId, encoded);
    final writeMs = sw.elapsedMicroseconds / 1000;
    sw.reset();
    final decoded = InkCodec.decode(await store.readPageJson(id, pageId));
    final loadMs = sw.elapsedMicroseconds / 1000;
    final bytes = await store.pageFile(id, pageId).length();
    report('page file: 3000 strokes', {
      'bytes': bytes,
      'encodeMapMs': encodeMs,
      'writeMs (json in isolate + atomic write)': writeMs,
      'readAndDecodeMs': loadMs,
      'strokes': decoded.length,
    });

    await launch(tester);
    await open(tester, 'Autosave');
    // Watch the UI isolate for stalls while autosave fires (1.2 s after the
    // last change) between strokes.
    var maxGapUs = 0;
    final watch = Stopwatch()..start();
    var last = 0;
    final ticker = Timer.periodic(const Duration(milliseconds: 2), (_) {
      final now = watch.elapsedMicroseconds;
      maxGapUs = math.max(maxGapUs, now - last);
      last = now;
    });
    final stats = await frames(() async {
      for (var i = 0; i < 3; i++) {
        await drawStrokes(tester, strokes: 1);
        await idle(tester, 1600); // autosave runs here
      }
    });
    ticker.cancel();
    report('autosave: drawing with saves in between', {...stats, 'maxEventLoopStallMs': maxGapUs / 1000});
    await close(tester);
  });

  testWidgets('long notebook: scrolling and memory', (tester) async {
    await notebookWith('50 pages', [for (var i = 0; i < 50; i++) handwriting(400, seed: i)]);
    await launch(tester);
    final before = ProcessInfo.currentRss;
    await open(tester, '50 pages');
    final stats = await frames(() async {
      await wheelScroll(tester, 20000);
      await wheelScroll(tester, -8000);
    });
    report('scroll: 50 pages x 400 strokes', {
      ...stats,
      'rssBeforeOpenMB': before ~/ (1 << 20),
      'rssAfterScrollMB': ProcessInfo.currentRss ~/ (1 << 20),
    });
    await close(tester);
    await idle(tester, 1500);
    report('memory: after closing 50 pages', {'rssMB': ProcessInfo.currentRss ~/ (1 << 20)});
  });

  testWidgets('large PDF: import, scroll, zoomed-out overview, memory', (tester) async {
    // A 600-page text PDF.
    final doc = pw.Document();
    for (var i = 0; i < 600; i++) {
      doc.addPage(
        pw.Page(
          pageFormat: gen.PdfPageFormat.a4,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Chapter ${i ~/ 20 + 1}, page ${i + 1}', style: const pw.TextStyle(fontSize: 20)),
              for (var l = 0; l < 38; l++)
                pw.Text('Line $l of page ${i + 1}: the quick brown fox jumps over the lazy dog.'),
            ],
          ),
        ),
      );
    }
    final file = File(p.join(tmp.path, 'big.pdf'));
    await file.writeAsBytes(await doc.save());

    final sw = Stopwatch()..start();
    await container.read(pdfImportServiceProvider).importPdf(file);
    report('pdf import: 600 pages', {'fileMB': (await file.length()) / (1 << 20), 'importMs': sw.elapsedMilliseconds});

    await launch(tester);
    final before = ProcessInfo.currentRss;
    sw
      ..reset()
      ..start();
    await tester.tap(find.text('big').first);
    await tester.pump();
    while (find.byType(PageCanvas).evaluate().isEmpty && sw.elapsedMilliseconds < 20000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final openMs = sw.elapsedMilliseconds;
    await idle(tester, 1500);
    final scroll = await frames(() async {
      await wheelScroll(tester, 30000); // ~25 pages
      await idle(tester, 600);
    });
    final afterScroll = ProcessInfo.currentRss;
    report('pdf scroll: 600 pages', {
      ...scroll,
      'openToFirstPageMs': openMs,
      'rssBeforeOpenMB': before ~/ (1 << 20),
      'rssAfterScrollMB': afterScroll ~/ (1 << 20),
    });

    for (var i = 0; i < 12; i++) {
      command(AppCommand.zoomOut); // down to the 25% minimum
    }
    await idle(tester, 1500);
    final overview = await frames(() async {
      await wheelScroll(tester, 20000); // ~90 pages at this zoom
      await idle(tester, 1000);
    });
    report('pdf zoomed out (many pages visible)', {
      ...overview,
      'zoom': zoomLabel(),
      'builtPages': find.byType(PageCanvas).evaluate().length,
      'rssMB': ProcessInfo.currentRss ~/ (1 << 20),
    });
    await close(tester);
    await idle(tester, 1500);
    report('memory: after closing the PDF', {'rssMB': ProcessInfo.currentRss ~/ (1 << 20)});
  });
}

Map<String, Object?> summarize(List<FrameTiming> timings) {
  if (timings.isEmpty) return {'frames': 0};
  double pct(List<int> sorted, double q) => sorted[math.min(sorted.length - 1, (sorted.length * q).floor())] / 1000;
  final build = timings.map((t) => t.buildDuration.inMicroseconds).toList()..sort();
  final raster = timings.map((t) => t.rasterDuration.inMicroseconds).toList()..sort();
  final worst = timings.map((t) => math.max(t.buildDuration.inMicroseconds, t.rasterDuration.inMicroseconds)).toList()
    ..sort();
  return {
    'frames': timings.length,
    'buildMs': {'p50': pct(build, .5), 'p90': pct(build, .9), 'p99': pct(build, .99), 'max': build.last / 1000},
    'rasterMs': {'p50': pct(raster, .5), 'p90': pct(raster, .9), 'p99': pct(raster, .99), 'max': raster.last / 1000},
    'framesOverBudget': worst.where((us) => us > _budgetUs).length,
    'percentOverBudget': (100 * worst.where((us) => us > _budgetUs).length / timings.length).toStringAsFixed(1),
  };
}
