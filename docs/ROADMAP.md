# Roadmap

## Done (1.0.0)

Library (folders, favorites, recents, trash), native macOS menu bar, handwriting engine and laser pointer, paper and page templates with saved page sizes, images and text boxes, PDF import and annotation, typed markdown notes, full-text search, vector PDF export (original pages kept, ink on top), JSON/Markdown export, backup and restore, light and dark themes, macOS build.

## Done (1.1.0)

Dockable object-style toolbar with saved opacity, automatic document previews, in-app update checks, and multi-file import with progress and per-file errors.

## Done (1.1.1)

The text toolbar now lets you drag or delete a box while typing. Recents shows opened documents in order of last access, newest first.

## Known limitations

- **Versions are not in backups**: a backup holds each document as it is now, not its version history. Versions live on this device only.

- **Bookmarks and page links in exports of imported PDFs**: exports of imported PDFs do not include Papyr bookmarks or page links yet. Notebooks without a PDF export both.

- **Exported links between pages** of an imported PDF may stop working, because pages are copied one at a time. External links and other annotations are kept.
- **Hold to snap** recognises lines, open polylines, triangles, rectangles, other polygons up to six corners, circles and ellipses; arcs and stars stay freehand.
- **Printing** works on macOS and iPad only for now (Windows: export a PDF and print it). Picture pages are not run through handwriting/text recognition, so text in a photo is not searchable yet.
- **Audio** works on macOS and iPad only for now (Windows needs a recorder plugin). Recording stops when you leave the notebook. Ink does not yet fade/replay in step with playback. Version snapshots do not copy audio files, and copied pages keep links to recordings of their old notebook (they play only there).
- **Pages moved out of an imported PDF** leave their page in the document's PDF file (unused, hidden); the file is not compacted yet. Text of PDF pages added to a notebook is not yet searchable.
- **Highlight snapping** needs a text layer; scanned PDFs get freehand highlights.
- **Handwriting search** works on macOS and iPad only (Apple Vision). Recognition quality depends on the writing; drawings and maths are not understood. The very first recognition on a Mac can take a minute or so while macOS prepares the model; later pages take well under a second.
- **Text boxes in PDF exports** use Arial (with its bold and italic faces) (or Helvetica if no system font is found), not the on-screen system font. Line breaks match the screen, but a long line can come out slightly wider or narrower. Animated GIFs show and export their first frame.
- **Stylus input** at 240 Hz and scanned PDFs have not been profiled (see PERFORMANCE.md).
- **Windows** has not been built or run yet; see below.

## Next

1. **Windows build.** The `windows/` runner exists (generated, untouched) and the app code already uses `NativeTitleBarWindowService`, Ctrl shortcuts and Explorer reveal there. Remaining: build and test on a Windows machine (`flutter build windows`), set the window title, minimum size and icon in `windows/runner`, check PDFium bundling and the file picker, test pen input with Windows Ink. `PdfOverlayMerger` opens the source with `FPDF_LoadDocument`, which on Windows reads the path in the local code page: test a non-ASCII user folder, and switch to loading from memory if it fails.
2. **Page links and outline**: a table of contents for long notebooks.
3. **Windows menus**: Windows has no global menu bar; the same `AppCommand`s can back an in-window menu or a command palette.

## Later

- **Images**: free rotation (only quarter turns now), and simple adjustments (brightness, contrast). Drags straight from a web browser (delivered as file promises) have not been tested.
- **Your own templates**: use a page of a PDF or an image as a reusable page background.

- **iPad, further.** Done: the iPad app (Pencil-only drawing, finger scrolling and pinch, Pencil double-tap, press-and-hold menus, native print, OCR and audio, library in iCloud Drive). Not yet tried on a real iPad: Pencil pressure and hover, double-tap, printing, the microphone and folder bookmarks were built against the Simulator only. Not yet: squeeze on Apple Pencil Pro, Split View/Stage Manager window sizes below 700 points, drag and drop between apps, and an iPhone layout.
- **Android.** The drawing engine and storage are platform-neutral; native services (print, OCR, audio, folder access) need Android versions.
- **Sync, further.** Done: the library can live in a synced folder (iCloud Drive, Dropbox, OneDrive), with changes picked up live, merging on save and conflicted copies. Not yet: merging two edits of the *same page* stroke by stroke (today the other version goes to Version History), sync of version history itself (it stays per computer), and a status for files the sync service has not finished downloading (iCloud "optimised storage" placeholders are skipped until they arrive).
- **Collaboration and AI features**, only as opt-in.
