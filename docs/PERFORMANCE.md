# Performance

## Targets

| Metric | Target |
| --- | --- |
| Idle memory | under 150 MB |
| Cold start | under 2 s |
| Drawing | 60 FPS |
| Autosave | not noticeable while writing |

## Measured (2026-12-15)

Machine: MacBook Air, Apple M1, 8 GB, macOS 27.2. Release build (`flutter build macos --release`), library with one notebook in the trash, three launches.

| Run | First frame after `main()` | Physical footprint (idle, ~6 s after launch) | RSS |
| --- | --- | --- | --- |
| 1 (cold) | 139 ms | 83 MB | 125 MB |
| 2 | 54 ms | 101 MB | 146 MB |
| 3 | 54 ms | 101 MB | 143 MB |

App bundle size: 81 MB on disk (universal binary, arm64 + x86_64, including PDFium).

**Reading these numbers**

- *First frame* is logged by the app (`main: First frame after N ms` in `logs/papyr.log`) and counts from the start of `main()` to the first rendered frame. It does not include the time macOS and the Flutter engine take to load before `main()` runs, typically a few hundred ms. End-to-end launch was well under the 2 s target in every run but was not timed to the millisecond.
- *Physical footprint* (from `footprint <pid>`) is what Activity Monitor shows as Memory. It is the fairer comparison against the 150 MB target. RSS also counts shared system frameworks and sits right at the target.
- The window was not visible during these runs (it opened on a background Space), so no page images were cached. With a document open, expect memory to grow with the PDF page cache, bounded at 14 rendered pages and 4096 px on the long side.

## Profiling pass (2026-12-15)

Same M1. Profile build (AOT, like release) driven by `integration_test/perf_test.dart`, window 1280 × 797 pt at 2× scale. Input is simulated at 125 Hz (a typical mouse or trackpad). Frame times come from the engine (`FrameTiming`); the budget is 16.7 ms (60 Hz). Raster is the GPU-thread time, build is the UI-thread time.

### What it found, and what changed

**1. Busy pages were redrawn in full on every frame.** Flutter's Impeller renderer does not keep layers as pixels, so the cached `ui.Picture` of a page's ink was replayed stroke by stroke for every frame of a new stroke. Measured before the fix:

| Drawing on a page with | Raster p50 | Raster p99 | Frames over 16.7 ms |
| --- | --- | --- | --- |
| 0 strokes | 1.6 ms | 2.2 ms | 0 % |
| 1000 strokes | 12.4 ms | 13.3 ms | 0 % |
| 3000 strokes | 30.2 ms | 44.2 ms | **100 %** |
| 3000 strokes, zoomed in | 23.6 ms | 50.3 ms | **100 %** |
| erasing on 3000 strokes | 30.2 ms | 34.9 ms | **100 %** |

Fix: pages with 150 strokes or more draw their committed ink from raster tiles (`InkTileCache`: 512 px tiles at the current zoom, only for the visible part of the page plus a one-tile ring). An edit re-renders only the tiles under it. While zooming, existing tiles are drawn scaled and are re-rendered once the zoom has been still for 150 ms. Lighter pages keep the vector picture, which is cheaper than holding tiles. Page-strip thumbnails use the same cache (a thumbnail is one tile).

**2. Autosave of a heavy page stalled the UI isolate for 45 ms.** Encoding was already in a background isolate, but turning 3000 strokes into JSON maps happened on the UI isolate first (about 20–30 ms), and so did turning parsed JSON back into strokes when a page loaded. Both now run in the background isolate (`DocumentStore.writePage` / `readPage`); strokes cross as plain records. The longest UI-isolate stall during drawing with saves went from **44.7 ms to 13 ms**.

### After

| Scenario | Raster p50 / p99 | Build p99 | Over 16.7 ms | Frame rate |
| --- | --- | --- | --- | --- |
| Drawing, empty page | 1.6 / 2.0 ms | 2.0 ms | 0 % | 71 fps |
| Drawing, 1000 strokes | 1.5 / 2.5 ms | 2.0 ms | 0.4 % (2 frames) | 69 fps |
| Drawing, 3000 strokes | 1.5 / 2.3 ms | 5.8 ms | 0 % | 68 fps |
| Drawing, 3000 strokes, zoomed in | 1.6 / 1.8 ms | 1.5 ms | 0 % | 70 fps |
| Zooming in and out, 3000 strokes | 1.5 / 2.1 ms | 6.3 ms | 0 % | — |
| Erasing across 3000 strokes | 0.6 / 2.1 ms | 4.1 ms | 0 % | 63 fps |
| Drawing while autosave runs, 3000 strokes | 1.5 / 2.0 ms | 0.6 ms | 0 % | 67 fps |
| Scrolling 50 pages × 400 strokes | 1.9 / 2.1 ms | 0.4 ms | 0 % | 69 fps |
| Scrolling a 600-page PDF | 1.4 / 1.8 ms | 0.4 ms | 0 % | 68 fps |
| Scrolling the same PDF at 25 % | 1.6 / 1.8 ms | 0.4 ms | 0 % | 72 fps |

The two slow frames at 1000 strokes are the first frame that renders the page's tiles (one 53 ms frame, once per page open or zoom change). The frame rate column shows that frames kept coming during input (each input event can schedule a frame, so it can exceed 60); what matters is that no frame misses its budget.

Other numbers from the same run:

- **Page file, 3000 strokes:** 3.2 MB of JSON. Writing it (encode and atomic write, all in the background) takes about 195 ms; reading and decoding about 77 ms. Neither blocks drawing.
- **600-page PDF (1.4 MB, text):** import 0.64 s (copy, page sizes, text index); opening to first page 0.5 s.
- **Memory** (RSS of the test process, which also holds the test harness and generated test data, so it is higher than the idle app): opening and scrolling 50 heavy pages added about 6 MB; after closing the 600-page PDF RSS was lower than before opening it. Neither showed growth with the number of pages visited, as expected from building only the pages near the viewport, a 14-render PDF cache and tiles only for visible areas.

Runs where macOS throttled a hidden or covered window (frame rate under 40 fps during continuous input) are flagged by the test and were discarded.

### Not yet measured

- **Real stylus input.** The simulated input is mouse-like at 125 Hz; an iPad-class pen (240 Hz) doubles the points per frame. The live stroke is re-outlined per frame, which stays cheap for normal strokes but grows with stroke length.
- **Scanned PDFs.** The test PDF is text. Image-heavy pages cost more to render; renders are already off the UI thread and cached.
- **Intel Macs and Windows.**

### Running it

```bash
flutter drive --profile -d macos --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart
```

Keep the window visible while it runs (about 2 minutes). Numbers are printed as `PERF …` lines and written to `build/perf/results.json`, with page snapshots for a visual check in `build/perf/*.png`. The test uses its own temporary library and database; it does not touch the real one.

## How to reproduce the launch numbers

```bash
flutter build macos --release
```

```bash
open -g build/macos/Build/Products/Release/Papyr.app; sleep 6; PID=$(pgrep -f "Release/Papyr.app/Contents/MacOS/Papyr"); footprint $PID | grep phys_footprint; ps -o rss= -p $PID
```

```bash
grep "First frame" ~/Library/Containers/app.papyr.papyr/Data/Library/Application\ Support/app.papyr.papyr/logs/papyr.log | tail -3
```

## Design choices that keep it light

- No web view or bundled browser engine. One native Flutter window.
- The PDF engine starts after the first frame (`pdfrxFlutterInitialize` is not awaited).
- SQLite opens on a background isolate (`NativeDatabase.createInBackground`), WAL mode.
- Ink is loaded per page when the page first scrolls into view, not when a document opens, and decoded off the UI isolate.
- Busy pages draw committed ink from raster tiles of the visible area only (see above).
- Strokes are stored as flat `Float32List` triplets, not objects per point.
- Library cards show a 360 px thumbnail PNG written at save time instead of rendering pages.
- The database is never written per pointer move. Ink lives in memory and on disk; the database only records page count, excerpt and timestamps after a save.
