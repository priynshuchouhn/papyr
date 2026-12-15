# Papyr — Architecture

Papyr is a local-first digital notebook for desktop (macOS first, Windows next).
This document records the architecture, the decisions behind it, the storage
schema and the known technical risks. It is the source of truth for structure;
update it when a decision changes.

## 1. Repository state at start

The repository was empty (no code, no configuration). Everything here was
created from `flutter create --platforms=macos,windows`. Windows platform
scaffolding is checked in from day one so that every dependency choice is
validated against both targets.

Toolchain: Flutter 3.47 stable, Dart 3.13, Xcode 27.

## 2. Guiding decisions

| Decision | Choice | Why |
|---|---|---|
| UI framework | Flutter desktop | One codebase for macOS/Windows, GPU canvas, no web wrapper |
| State / DI | Riverpod 3 | Compile-safe DI, easy test overrides |
| Hot-path state | Plain `ChangeNotifier` controllers | Drawing must not go through a provider graph on every pointer event |
| Routing | go_router | Declarative, shell routes for the sidebar layout |
| Metadata | SQLite via Drift (background isolate) | Typed queries, migrations, FTS5, never blocks UI |
| Document content | JSON files on disk, one file per page | Large ink payloads stay out of SQLite; per-page lazy load and save |
| PDF | pdfrx (PDFium) for rendering/text; `pdf` for export | Maintained, PDFium quality, text geometry for highlight snapping |
| Typed notes | Markdown source with live styling in a `TextField` | Zero heavy editor dependency, plain-text storage, trivially searchable |
| Backup | Zip (archive package) | Single portable file, merge-restore |

Rejected: Electron/web views (spec), flutter_quill/super_editor (heavy, large
dependency surface for the feature set we need), Isar/Hive (FTS and migrations
weaker than SQLite), storing strokes in SQLite (row churn on every autosave,
poor locality).

## 3. Module layout

```
lib/
  main.dart                    bootstrap: logging, paths, DB, pdfium init
  app/
    app.dart                   MaterialApp.router, theme, global shortcuts
    router.dart                go_router configuration
    theme/                     design tokens + ThemeData (light/dark)
    config/                    app constants
  core/
    database/                  Drift database, tables, migrations, FTS
    filesystem/                AppPaths, atomic writes, DocumentStore
    models/                    document/page/paper/ink models (pure Dart)
    services/                  platform abstractions (file picker, window,
                               shortcuts/input, logging, URL opening)
    errors/                    AppException hierarchy
    utils/                     ids, debouncer, formatting
  features/
    library/                   notebooks + folders: repository, providers,
                               sidebar, list/grid workspace, dialogs
    editor/                    notebook editor: session controller, autosave,
                               page list, toolbar, page management
    drawing/                   drawing ENGINE (no notebook knowledge):
                               ink model, geometry, smoothing, hit testing,
                               tools, history, painters
    pdf_viewer/                PDF import/validation, page rendering cache,
                               text-snapped highlighting
    notes/                     typed notes: markdown controller + editor
    search/                    FTS repository + results view
    export/                    PDF export, JSON export, backup/restore
    settings/                  settings store + screen
  shared/
    widgets/                   reusable presentational widgets
    extensions/
```

Rule of dependency direction: `features/* → core/*`, `features/editor →
features/drawing`, never the reverse. `features/drawing` imports nothing from
other features, so it can be reused by a future iPad target or a whiteboard.

Presentation widgets never touch the database or filesystem. They call
controllers/repositories exposed through Riverpod providers.

## 4. Platform abstraction

Platform-specific behaviour sits behind small interfaces in
`core/services/`:

| Interface | macOS | Windows |
|---|---|---|
| `FilePickerService` | file_picker (NSOpenPanel/NSSavePanel) | file_picker (IFileDialog) |
| `WindowService` | MethodChannel `papyr/window` → `NSWindow.performDrag`, zoom; transparent full-size title bar, traffic-light insets | Native title bar, no insets, no-op drag |
| `PlatformShortcuts` | ⌘-based activators | Ctrl-based activators, Ctrl+Y redo |
| `ExternalOpener` | url_launcher (`open`) | url_launcher (`ShellExecute`) |

Nothing in business logic checks `Platform.isMacOS`; only the service
implementations and the provider that selects them do.

### 4b. iPad

The iPad target (`ios/`, `TARGETED_DEVICE_FAMILY = 2`, iPadOS 15+) runs
the same code. `ios/Runner/AppDelegate.swift` answers the same channels
as the macOS runner: `papyr/window` (printing through
`UIPrintInteractionController`, pasteboard change count, folder
bookmarks), `papyr/ocr` (Vision), `papyr/audio` (AVAudioRecorder) and
`papyr/pencil`, which reports Apple Pencil double-taps
(`UIPencilInteraction`) with the user's preferred action. The window
service is `NativeTitleBarWindowService`: no custom title bar, so no drag
area. `app.dart` wraps the app in a safe-area frame on iOS.

Input: with "Draw with Apple Pencil only" (the default on iPad) only
`PointerDeviceKind.stylus` draws; touch goes to the scroll view
(`dragDevices` includes touch) and to two-finger pinch zoom in
`EditorViewport`. With it off, one finger draws, and a second finger
landing within 350 ms of the first turns the gesture into a pinch and
takes the fresh stroke back (`DrawingController.cancelFreshTouch`).
`ContextMenuRegion` opens on a long press as well as a secondary click.
Pencil hover reaches the same `MouseRegion.onHover` path as a mouse, so
the eraser and brush previews follow it.

## 4a. Menu bar and commands

`lib/app/menu/` holds the macOS menu bar.

- `AppCommand` lists every menu action. Screens bind the ones they support by wrapping their content in a `CommandScope`; the menu shows unbound commands as disabled.
- `CommandRegistry` stacks scopes in mount order. The newest scope wins, and commands it does not bind fall through to screens underneath, so File → New Notebook works while a document is open. Listeners hear about changes only when the set of available commands changes, so rebuilding a screen does not resend the menu to the OS.
- `AppMenuBar` builds a `PlatformMenuBar` on macOS only, and is a no-op elsewhere. Edit → Undo, Redo, Cut, Copy, Paste and Select All go to the focused text field when there is one, using the text field's own intents, and otherwise to the screen's command.
- In-window `CallbackShortcuts` stay as they are and call the same functions. The engine gives key presses to Flutter first and passes only unhandled ones to the menu (`FlutterViewController performKeyEquivalent:`), so a shortcut never fires twice. Plain-key shortcuts (tool letters, PageUp/PageDown) are left out of the menu so they never compete with typing.

## 5. Storage

### 5.1 Layout

```
<Application Support>/            (macOS: ~/Library/Application Support/app.papyr.papyr)
  database/app.sqlite             metadata + FTS5 index (WAL mode)
  documents/<docId>/
    document.json                 versioned manifest: title, kind, ordered page list
    pages/<pageId>.json           versioned ink for one page
    pages/<pageId>.items.json     images and text boxes on that page (only if any)
    pages/<pageId>.ocr.json       handwriting recognised on that page (a cache)
    assets/<crc>-<size>.<ext>     placed images, stored once per document
    source.pdf                    imported PDF, copied once, never modified
    note.md                       typed note body (markdown)
    thumbnail.png                 library preview
  versions/<docId>/               saved versions (see Version history)
  backups/                        default backup destination
  logs/papyr.log                  rotating log
```

### 5.2 Document manifest (`document.json`, schema v1)

```json
{
  "schema": 1,
  "id": "…", "kind": "notebook|pdf|note", "title": "…",
  "createdAt": "ISO-8601", "updatedAt": "ISO-8601",
  "pages": [
    { "id": "…", "width": 595.0, "height": 842.0,
      "background": { "type": "ruled|grid|dotted|blank|pdf",
                      "spacing": 28.0, "pdfPage": 0 } }
  ]
}
```

A PDF document is a notebook whose pages have `pdf` backgrounds. One editor
handles both; blank pages can be inserted between PDF pages.

### 5.3 Page ink (`pages/<pageId>.json`, schema v1)

```json
{ "schema": 1, "strokes": [
  { "id": "…", "tool": "pen|pencil|highlighter", "color": 4280361249,
    "width": 2.4, "shape": false, "pts": [x, y, pressure, x, y, pressure, …] } ] }
```

Coordinates are page points (1/72 in), independent of zoom and DPI, so the
same data renders crisply at any zoom and exports as vectors. Points are
rounded to 2 decimals to keep files small.

### 5.3a Page items (`pages/<pageId>.items.json`, schema v1)

```json
{ "schema": 1, "items": [
  { "type": "image", "id": "…", "asset": "1a2b3c4d-48213.jpg", "rect": [x, y, w, h] },
  { "type": "text", "id": "…", "origin": [x, y], "width": 280, "text": "…",
    "fontSize": 16, "color": 4280230960 } ] }
```

Items live in their own file, so the ink format is unchanged and a version
of Papyr without items still opens the page (it just doesn't show them).
Only the file that changed is rewritten: typing in a text box never
rewrites a heavy ink file. An asset name is a plain file name (anything
path-like is refused on load). Images larger than 4096 px, and WebP/BMP,
are re-encoded on import (PNG if transparent, else JPEG). Unused image files
are deleted when the notebook closes, after everything is saved, and only if
images were removed in that session; undo history ends with the session, so
nothing can still refer to them. Backups zip the document folder, so assets
come along.

### 5.4 Write safety

- Every file write goes through `AtomicFile.write`: write `name.tmp`, flush,
  then rename over the target (atomic on APFS and NTFS). A crash leaves either
  the old file or the new one, never a torn file.
- A file that fails to parse is moved aside to `name.corrupt-<ts>` and logged;
  it is never silently overwritten.
- Page JSON is encoded and written in a background isolate.

### 5.5 Autosave strategy

Pointer events only mutate in-memory models. A page becomes *dirty* when a
stroke is committed (pointer up), erased or moved. The `AutosaveScheduler`
flushes dirty pages:

- 1.2 s after the last edit (debounce), but at most 6 s after the first
  unsaved edit during continuous work;
- immediately on: leaving the editor, app lifecycle `inactive/hidden/paused`,
  window close (`AppLifecycleListener.onExitRequested` waits for the flush).

Metadata rows (`updatedAt`, page count) and the search index are updated in
the same flush; the thumbnail is regenerated if page 1 changed.

### 5.6 Database schema (Drift, schemaVersion 1)

```sql
CREATE TABLE folders (
  id TEXT PRIMARY KEY, name TEXT NOT NULL,
  parent_id TEXT NULL REFERENCES folders(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);

CREATE TABLE documents (
  id TEXT PRIMARY KEY, title TEXT NOT NULL,
  kind INTEGER NOT NULL,              -- 0 notebook, 1 pdf, 2 note
  folder_id TEXT NULL REFERENCES folders(id) ON DELETE SET NULL,
  is_favorite INTEGER NOT NULL DEFAULT 0,
  page_count INTEGER NOT NULL DEFAULT 0,
  excerpt TEXT NOT NULL DEFAULT '',   -- first lines of typed notes for previews
  created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  opened_at INTEGER NULL, trashed_at INTEGER NULL);
CREATE INDEX documents_folder ON documents(folder_id);
CREATE INDEX documents_updated ON documents(updated_at);

CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE VIRTUAL TABLE search_index USING fts5(
  entity_id UNINDEXED, entity_type UNINDEXED,   -- 'document' | 'folder' | 'pageText' (text boxes + handwriting)
  title, body, tokenize = 'unicode61 remove_diacritics 2');
```

`body` holds typed-note text today. Handwriting recognition and OCR will write
recognized text into the same `body` column (or a future `ocr` column added by
migration), so search needs no redesign.

Migrations: `MigrationStrategy.onUpgrade` runs numbered steps
(`from < 2 → …`). Every schema change bumps `schemaVersion` and adds a test.

### 5.7 Library files and sync

The library is files; the database is an index of them, rebuilt on launch
and whenever the files change. Besides each document's folder there is
`documents/<id>/meta.json` (folder, favourite, trash date) and
`folders/<id>.json` (name, parent). `LibraryRepository` writes these on every
change (a failed write is logged, never fatal: the next change or scan
catches up). Libraries from before this get the files once
(`writeAllLibraryFiles`, settings key `libraryFilesWritten`).

`AppPaths` separates `root` (this computer: database, versions, logs, tmp)
from `libraryRoot` (documents and folders). By default they are the same;
Settings › Choose Folder… sets `libraryRoot` to a `Papyr Library` folder in
a folder the user picks. `LibraryLocation` copies the documents there (each
into a `.part-` folder, checked file by file, then renamed into place; a
document the folder already has is kept, or ours goes beside it if it was
edited later), stores the choice (on macOS a security-scoped bookmark, so the
sandboxed app keeps access; entitlement `files.bookmarks.app-scope`) and
removes the local copies. `main.dart` then builds a fresh `ProviderContainer`
for the new paths (`relaunchLibraryProvider`), after flushing every open
document. A folder missing at launch falls back to the local library with a
banner (`missingLibraryLocationProvider`).

`LibraryScanner` reconciles: folder files into rows (parents first; a parent
that has not arrived yet, or a cycle made by two computers, puts the folder at
the top level), document folders into rows (a folder without `document.json`
is still arriving and is skipped), rows with no folder are removed. Search is
re-indexed only for documents whose searchable files changed, judged by a
local stamp file (`database/library_index.json`) of file sizes and times.
`LibrarySync` runs a scan on launch and on app resume and, for a chosen
folder, after file-system events (debounced 1.5 s) and every 30 s.

Two kinds of conflict:

- **Open documents.** `NotebookSession` and `NoteSession` remember the size
  and time of every file they read or write. A scan that reports their
  document changed makes the editor call `reloadFromDisk()`, which only acts
  when nothing is unsaved here and a file really differs (so our own saves
  are ignored). A save that finds files changed underneath first stores the
  disk state as a version ("Changes from another computer"), then merges the
  manifest (`mergeManifests`: their new pages go after the page they followed,
  deletions on either side are not applied, their title wins unless ours
  changed, recordings are unioned); pages edited only there are re-read, pages
  edited on both sides are written from here. The editor shows a message.
- **Sync-service copies.** `SyncConflicts` recognises names like
  `document 2.json`, `x (Ann's conflicted copy 2026-01-02).json`,
  `x-LAPTOP.json` and `x (1).json` beside a known file (the part between stem
  and extension starts with a space, dash, underscore or bracket and has no
  dot). Each set with the same suffix becomes a new document, "… (conflicted
  copy)", made from the original with those files swapped in; copies of minor
  files (`meta.json`, thumbnails, OCR caches) are simply removed.

## 6. Drawing engine

```
features/drawing/
  model/       InkPoint, Stroke (immutable, cached path + bounds), PageInk
  geometry/    StrokeOutliner (variable-width outline from pressure),
               InputSmoother (streamline filter), ShapeBuilder, hit testing;
               PageItem (ImageItem, TextItem) + ItemCodec
  tools/       ToolKind, ToolSettings, EraserMode
  history/     InkEdit {pageId, removed, added, removedItems, addedItems}
               + UndoHistory
  controller/  DrawingController: gesture → edits, selection state;
               LaserTrail (temporary laser marks, never saved)
  render/      InkPainter (committed strokes via cached ui.Picture),
               LiveInkPainter (in-progress stroke, lasso, selection, cursor),
               LaserPainter (laser trail, its own repaint layer),
               PaperGeometry (patterns and templates as lines, dots
               and labels), PaperPainter (draws it on screen)
```

- **Input**: `Listener` on each page receives raw pointer events (mouse,
  stylus, inverted stylus = eraser). Trackpad gestures arrive as
  `PointerPanZoom*` and are used only for scrolling/zooming.
- **Smoothing**: a streamline filter on input plus quadratic-midpoint curves
  on output. Pressure is used for stylus input; mouse/trackpad strokes derive
  a gentle simulated pressure from velocity.
- **Rendering**: each page stacks three layers, each in its own
  `RepaintBoundary`: paper/PDF, committed ink, and live ink (only the
  current stroke repaints per pointer move). Committed ink on a light page
  is a cached `ui.Picture`, appended incrementally when a stroke is added.
  From 150 strokes up it is drawn from raster tiles of the visible area
  (`InkTileCache`), because Impeller replays a picture in full on every
  frame; `PageInk.lastChangeBounds` tells the cache which tiles an edit
  touched. See PERFORMANCE.md for the measurements behind this.
- **Erasing**: *stroke* mode removes intersecting strokes; *precise* mode
  splits strokes at the erased points. Both are expressed as `InkEdit`s, so
  undo/redo is uniform.
- **Paper and templates**: `PaperGeometry.of(size, background)` turns a
  page background into plain lines, dots and text labels in page points.
  The editor, page-strip and library thumbnails, and PDF export all draw
  from it, so a template looks the same everywhere and exports as vector
  lines with real (selectable) text. Templates lay out from the page size:
  the weekly planner switches between 2 × 4 and 4 × 2, the daily planner
  drops its notes column on narrow pages. A manifest names the style; a
  version that does not know a name shows a blank page and keeps the ink.
  Saved page sizes live in the `app_settings` table as JSON.
- **Images and text boxes**: `PageInk` holds `items` next to strokes, and
  `InkEdit` carries item changes too, so insert, move, resize, restyle,
  delete and text edits are ordinary undo steps. They are drawn by
  `PageItemsLayer` (widgets: `Image.file` decoded at a power-of-two width
  for the zoom, and `Text`) between the paper and the ink, so handwriting
  goes over pictures. Item-only edits leave the ink caches untouched. The
  text tool opens a `TextBoxEditor` over the box; nothing changes on the
  page until editing ends (an empty new box is dropped, an emptied box is
  deleted). Display and editing share one `TextStyle`, and PDF export uses
  the line breaks measured by the same `TextPainter`, so text wraps the same
  on screen, while editing and in the PDF. The select tool picks an item by
  clicking it, drags it, resizes a single item from its corner (images keep
  their proportions, text boxes change width), and double-click edits text.
  The eraser ignores items. Images can also be pasted or dropped:
  `ClipboardService` (plugin `pasteboard`) reads copied image files first,
  because Finder also puts a file's icon on the clipboard, then image data,
  then plain text (pasted as a text box); ⌘V is handled only while the
  canvas itself has focus, and the Paste menu item falls back to the same
  command. Each page is a `DropTarget` (plugin `desktop_drop`) that
  highlights while files are over it; dropped files from outside the
  sandbox are read through their security-scoped bookmark. Pasted and
  dropped images centre on the pointer, stay inside the page, cascade when
  there are several, and form one undo step. The format is read from the
  bytes, not the name; TIFF, WebP and BMP are converted on import.
  Text is indexed for search in its own
  `pageText` row per notebook, so it never replaces a PDF's extracted text.
- **Help**: `features/help` holds the help topics and `ShortcutTable`
  (keys built through `PlatformShortcuts`, so Windows shows Ctrl), the
  help window, and the welcome tour. `HelpFlows` is called from the
  Help menu (through the router's navigator context, since the menu bar
  sits above the navigator), the sidebar, and once on first launch with an
  empty library (`welcomeSeen` in settings; `welcomeOnFirstRunProvider`
  turns it off in tests). The tour's buttons run commands through the
  `CommandRegistry`.
- **Export choices**: `ExportOptions` (format, pages, flatten,
  annotations, resolution) go to `ExportService.export`. Vector PDF export
  works on a manifest cut down to the chosen pages. Flattened PDFs and
  PNG/JPEG pictures use `PageRasterizer` (the thumbnail renderer at any
  size: paper or PDF page, images, text, ink); JPEG is encoded on an
  isolate. Printing exports the vector PDF and hands it to PDFKit's
  `NSPrintOperation` as a sheet (`printPdf` on `papyr/window`; needs the
  `com.apple.security.print` entitlement).
- **Import**: `DocumentImporter` makes notes from Markdown/text and
  notebooks from pictures. Pictures go through `NotebookSession.
  insertImagePages`, which stores each picture (converted or shrunk as
  for placed images), writes a full-page `ImageItem` and adopts the
  pages, so library import and the editor's Insert Pictures as Pages
  share one path.
- **Audio**: `AudioService` (`papyr/audio` channel → `AudioBridge` in
  `MainFlutterWindow.swift`, AVAudioRecorder/AVAudioPlayer) records AAC to
  `documents/<id>/audio/<rec>.m4a`; the manifest lists `recordings`.
  `AudioController` (one per open notebook) keeps the recording clock
  (pauses excluded) and `DrawingController.audioClock` stamps each new
  stroke with `[recordingId, ms]` (`Stroke.audio`, JSON `audio`). Playback
  starts 2 s before a stroke's stamp. Leaving the notebook stops and keeps
  a running recording. Needs the `device.audio-input` entitlement and
  `NSMicrophoneUsageDescription`.
- **Tabs**: `OpenTabs` (in `openTabsProvider`, saved in settings) is
  the list of open documents. Only the document in front has a live
  session: switching tabs flushes it and `pushReplacement`s the route, so
  memory stays that of one document. Each tab remembers its page.
- **Pages across documents**: `PageTransfer` copies page files (ink,
  items with their images re-added, handwriting text) under new ids. A
  document still has one `source.pdf`: PDF pages are appended to the
  target's PDF with PDFium (`FPDF_ImportPagesByIndex`), so existing page
  indexes stay valid and export keeps vector PDF pages. When the target is
  the open document, the session adopts the pages and reopens its PDF
  (the old renderer is kept until close, because rename-over keeps the old
  file readable). Targets get a version snapshot first.
- **Image tools**: an `ImageItem`'s `rect` is where it sits after
  cropping and turning; `crop` (fractions of the picture) and
  `quarterTurns` say what is shown, so the picture file is never changed.
  `ImageCrop` holds the picture fixed on the page (same scale, same turn)
  while handles move the crop's edges in the picture's own frame, which
  works at any turn. One `paintImage` is used by thumbnails and clipboard
  pictures; the editor uses `RotatedBox` + a clipped, offset `Image`; PDF
  export clips and rotates with a transform.
- **Rich text**: a `TextItem` keeps plain `text` plus `runs` (`TextRun`:
  start, end, `TextMarks` bold/italic/underline/strike/colour), sorted,
  non-overlapping and only for styled text, saved as `"runs"` in the items
  file (older files have none). While typing, `RichRuns.adjust` diffs the
  old and new text (common prefix and suffix) so styles move with edits and
  new text takes the style before it. Lists are plain-text markers ("• ",
  "1. ") handled by `TextLists`. `layoutLines()` splits each line where the
  style changes so PDF export draws each piece with Arial Bold / Italic /
  Bold Italic (Helvetica faces when Arial is missing).
- **Hold to snap**: while inking, a 550 ms timer restarts whenever the pen
  moves more than 3 px. When it fires, `ShapeRecognizer` tries a line, an
  open polyline, and for closed strokes the better of a polygon (corners
  from Ramer–Douglas–Peucker, near-straight corners merged; four right
  angles become a true rectangle) and an ellipse/circle, each accepted only
  if the stroke stays within 4.5 % of the shape's size and is not much
  longer than it (so handwriting is left alone). The snapped shape is
  committed as an `isShape` stroke with the current tool. Shape strokes are
  drawn with straight segments so corners stay sharp.
- **Ruler**: `Ruler` (page points, centre and angle) lives in the drawing
  controller. Pointer-downs on it move it, or turn it from its ends; an ink
  stroke starting within 24 px outside a long edge has every point
  projected onto that edge's line.
- **Tool settings**: `ToolSettings` (app-wide) holds each ink tool's colour
  and width, custom colours (newest first, at most 12) and saved pens
  (`PenPreset`: tool, colour, width; at most 9). It is saved as JSON under
  the `toolSettings` key of the settings table half a second after a change
  and restored at launch; unknown or broken values keep their defaults.
- **Version history**: `VersionStore` keeps snapshots in
  `versions/<docId>/<versionId>/` (manifest, ink and item files, note text,
  thumbnail; `version.json` written last marks a complete one) with images in
  a shared, content-named pool `versions/<docId>/assets/`. The imported PDF is
  never copied (it does not change). `VersionTimer` makes sessions take one
  before the first save of a visit, then at most every 10 minutes after a
  save, and on close; a fingerprint of file names, sizes and times skips
  versions identical to the newest. Snapshots run inside the session's save
  queue, so no save is half-written while files are copied. Automatic
  versions: all from the last 24 h, then one a day for 30 days, at most 60;
  named ones are never thinned. `VersionService` restores in place (saving
  the current state first as "Before restoring", keeping the title) or as a
  new document, then rebuilds search text and schedules handwriting.
- **Page navigation**: bookmarks are a `bookmark` name on the page's entry
  in `document.json`, so they move with the page; links are a `link` page
  id on a text box. `PageNavigator` (sidebar) shows previews, bookmarks, and
  the source PDF's outline read through pdfrx (`loadOutline`), mapped to
  the notebook pages that show those PDF pages. In vector PDF export the
  builder writes bookmarks as the outline and links as named-destination
  link annotations.
- **Copy and paste**: ⌘C keeps the selection as vectors in an app-wide
  `InkClipboard` (strokes, items, and the bytes of their images) and puts a
  PNG of it on the system clipboard for other apps. The system clipboard's
  change count (macOS, `papyr/window`) is recorded at copy time; ⌘V pastes
  the vectors while that count is unchanged, else whatever was copied later.
  A paste is one undo step: at the pointer if it is over a page, else in the
  same place (nudged 16 pt when it would cover the original); image files
  are re-added to the target notebook (deduplicated by content).
- **Handwriting search**: `HandwritingIndexer` (app-wide) draws a page's ink
  alone on white (`HandwritingImage`, highlighter left out) and sends the PNG
  to `HandwritingRecognizer`; on macOS that is Apple's Vision
  (`VNRecognizeTextRequest`, accurate, on device) through the `papyr/ocr`
  channel in `MainFlutterWindow.swift`. Results go to
  `pages/<id>.ocr.json` with the ink file's stamp (modified time and size),
  so a page is read again only after its ink was saved. A save schedules
  the notebook 3 s after writing pauses; a startup scan catches up on
  notebooks changed elsewhere; pages are read one at a time with a short
  gap. The notebook's `pageText` search row is rebuilt from text boxes and
  recognised lines. "Search handwriting" in Settings turns it off (and
  takes handwriting out of search). Search queries are re-run when the
  index changes: drift's cached query streams cannot see writes to the FTS
  table, so `SearchRepository` announces them with `notifyUpdates`.
- **Laser pointer**: a gesture goes to `LaserTrail` instead of the page.
  Each point disappears one second after it was drawn, so a moving pointer
  leaves a short fading tail and the rest fades within a second of lifting.
  It never touches `PageInk`, undo or autosave. The trail is painted in its
  own `RepaintBoundary`, driven by frame callbacks only while something is
  visible; segments are grouped into 8 fade levels to keep draw calls low.
- **Selection**: rectangle and lasso select strokes and items (a marquee
  takes items it touches, a lasso items whose centre it encloses); the
  selection can be moved, duplicated, recoloured or deleted.
- **Shapes**: line, arrow, rectangle, ellipse are generated as constant-width
  strokes so erasing, selection and export treat them uniformly.
- **PDF text highlight**: on PDF pages, a highlighter stroke over text snaps to
  the character boxes from PDFium and is stored as straight highlighter
  strokes per line.

## 7. Search

`SearchRepository` maintains the FTS5 table. Documents are (re)indexed on
create/rename/save, folders on create/rename. Queries are tokenised and every
token is turned into a quoted prefix match (`"tok"*`), so user input never
reaches FTS syntax unescaped. Trashed documents are excluded at query time.

## 8. Export

- **PDF**: everything stays vector. The `pdf` package writes an overlay
  document with one page per output page: paper and ink for paper pages, ink
  alone on a transparent page for PDF pages. `PdfOverlayMerger` then uses
  PDFium (`pdfium_dart` bindings) to build the output: each original page is
  copied whole with `FPDF_ImportPagesByIndex` (text, vectors, fonts, links and
  annotations kept), and its ink page is wrapped as a form XObject
  (`FPDF_NewXObjectFromPage`) and placed on top with a matrix that accounts
  for the page's crop box and `/Rotate`. Paper pages are copied from the
  overlay as they are. The original PDF is opened read-only and never touched.
  - PDFium is not thread-safe, and pdfrx registers font-lookup callbacks that
    belong to its worker isolate, so the merge runs on that worker through
    `PdfrxEntryFunctions.compute`. Calling PDFium from any other isolate
    crashes as soon as a page needs a substitute font.
  - If PDFium cannot rewrite a file, export falls back to the old method
    (PDF pages as 144 dpi JPEG under vector ink) and tells the user so.
- **JSON**: one self-describing file (`format: papyr-document`) with the
  manifest, every page's strokes and the typed note body.
- **Backup**: a `.papyrbackup` zip with `manifest.json` (folders + document
  rows) and every document directory. Restore is a merge: documents in the
  backup replace documents with the same id; others are untouched.

## 9. Technical risks

| Risk | Impact | Mitigation |
|---|---|---|
| Pointer pressure on macOS varies by device (mouse reports 0/1) | Flat or erratic strokes | Use pressure only for stylus kinds, simulated pressure otherwise |
| Stylus drags captured by scroll views | Drawing scrolls the page | Custom `ScrollBehavior` with drag devices limited to trackpad/touch |
| Large pages (10k+ points) repaint cost | Dropped frames | Cached `ui.Picture` per page, live layer isolated, viewport-lazy pages |
| PDF memory at high zoom | RAM spikes | Render size capped (4096 px), LRU image cache with explicit dispose |
| PDFium binary fetched at build time | Offline first build fails | Documented in README; cached after first build |
| Export of very large PDFs | Memory/time | Pages rendered sequentially; PDF assembly in an isolate |
| Crash during save | Data loss | Atomic rename writes, flush on lifecycle events |
| Raster PDF export loses selectable text | Lower fidelity | Documented; vector page import is on the roadmap |
| FTS5 availability | Search broken | sqlite3 build hook bundles SQLite with FTS5; covered by tests |

## 10. Phased plan

| Phase | Scope | Done when |
|---|---|---|
| 0 | Scaffold, theme, router, platform services, logging | App launches with designed shell |
| A | DB, storage, notebooks/folders CRUD, favorites, recents, trash | Data persists across restarts; repository tests pass |
| B | Editor: pages, paper styles, sizes, add/duplicate/delete/reorder | Page model persists; tests pass |
| C | Drawing engine: tools, smoothing, eraser, selection, shapes, undo, zoom | Strokes persist; geometry/history tests pass |
| D | PDF import/validation, rendering, annotation, text highlight | PDF annotations persist; source file untouched |
| E | Typed notes | Markdown persists, styled editing works |
| F | FTS search | Search across titles, folders, note text |
| G | Export PDF/JSON, backup/restore | Round-trip test passes |

## 11. Package audit (verified 2026-12-15)

| Package | Version | Use | Notes |
|---|---|---|---|
| flutter_riverpod | 3.5 | DI/state | first-party community standard |
| go_router | 18.2 | routing | flutter.dev publisher |
| drift / drift_dev | 2.36 | SQLite ORM, migrations | active, release 2026-12 |
| sqlite3 | 3.9 | native SQLite (FTS5) via build hooks | transitive via drift |
| path_provider, path | 2.1 / 1.9 | paths | flutter.dev / dart.dev |
| pdfrx | 3.0 | PDFium rendering + text geometry | active; macOS+Windows |
| pdf | 3.13 | PDF export | active |
| file_picker | 13.6 | open/save panels | active; macOS+Windows |
| archive | 4.7 | backup zip | active |
| url_launcher | 6.3 | open links/data folder | flutter.dev |
| uuid, logging, collection | — | utilities | dart.dev / well-known |
