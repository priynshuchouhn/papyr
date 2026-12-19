# Papyr

A lightweight, local-first digital notebook for handwriting, PDF annotation and typed notes.
Native Flutter app for macOS and iPad, with the platform-specific code behind interfaces so Windows can follow.
Everything stays on your machine: no account, no cloud. The only thing Papyr asks the internet is whether a newer version exists (once a day; Settings › Updates turns it off).

## Features

- **Library**: notebooks, PDFs and typed notes; nested folders (drag to move); favorites; recents; trash with 30-day purge; grid/list, sort and filter.
- **Audio recording**: record a lecture or meeting into a notebook (microphone button or ⌥⌘R), pause and resume, and stop. Ink you write while recording is linked to that moment: select it and press ▶ to hear what was said just before you wrote it. Recordings are listed in the top bar to play, rename or delete; they stay in the notebook's folder (AAC `.m4a`) and go into backups.
- **Tabs**: every document you open gets a tab; switch with a click, ⌃Tab / ⌃⇧Tab or ⇧⌘] / ⇧⌘[, drag to reorder, ⌘W or middle-click to close. Going back to the library keeps tabs open, each tab remembers its page, and tabs come back after a restart.
- **Pages across documents**: move or copy pages to another notebook or into a new one (page list → right-click, or Page › Move or Copy Pages…), insert pages from another notebook or PDF, or insert a whole PDF file (Page › Insert PDF…). Imported PDF pages stay real PDF pages (text, links); ink, text, images and recognised handwriting come along; the receiving document keeps a version from before.
- **Image tools**: crop (drag the handles or slide the picture; Return keeps it, Esc cancels, Reset shows it all again), rotate left or right, and lock or unlock proportions (⇧ while resizing does the opposite; Original proportions puts them back). Exports and thumbnails show images exactly as cropped and turned; the full picture is kept, so a crop can always be undone or widened later.
- **Rich text boxes**: bold, italic, underline and strikethrough (⌘B, ⌘I, ⌘U, ⇧⌘X, or the bar above the box), colour for just the selected words, and bulleted or numbered lists (⇧⌘8, ⇧⌘7; Return continues a list, Return on an empty item ends it). With boxes selected rather than open, the styles apply to the whole box. PDF export keeps every style.
- **Hold to snap, and a ruler**: draw a line, rectangle, triangle, circle or other simple shape and keep the pen still for a moment; it becomes a clean shape (a line's end still follows the pen). Works with every pen and the highlighter. The ruler (U, or the ruler button) lies on the page: drag its middle to move it, its ends to turn it (snapping to 15°); ink started just outside its edge runs exactly along it.
- **Toolbar**: tools drawn as objects that rise when picked (by click or shortcut), in a bar that keeps one size for every tool. Drag it to any edge, shrink it into a corner, and it fades away while the pen is down so it never covers the page or a screen recording. Thickness, opacity and saved pens open from the tool in use; actions for a selection appear beside the selection.
- **Colours and saved pens**: mix any colour (colour square, hue bar or hex code) and keep it in My colours; the newest show on the toolbar. Save up to 9 pens (tool, colour, width and opacity) and switch with one click or the keys 1–9. Tool choices, colours and pens are remembered between launches.
- **Version history**: Papyr keeps versions of every notebook and note: as it was when you started editing, every 10 minutes while you work, and when you close it. You can also save a named version. File › Version History… (or right-click in the library) restores one, or keeps it as a copy. A restore first saves what was there, so it can be undone. Automatic versions are thinned to one a day after 24 hours and dropped after 30 days; named ones stay until you delete them.
- **Page navigation**: a sidebar with page previews, bookmarks, and an imported PDF's own table of contents; Go to Page (⌥⌘G); bookmark a page (⇧⌘B); link a text box to another page (⌘-click follows it). Exported PDFs keep bookmarks as their outline and links as clickable links.
- **Handwriting**: pen, pencil, highlighter, stroke and precise eraser, lasso and marquee selection (move, recolor, duplicate, delete, cut, copy and paste between pages and notebooks; other apps get a picture), shapes (line, arrow, rectangle, ellipse; Shift constrains), and a laser pointer whose glowing trail fades after a second and is never saved. Images (PNG, JPEG, GIF, WebP, BMP, TIFF) and text boxes on any page, under the ink: insert, paste (⌘V puts clipboard images, or text as a text box, where the mouse is) or drop image files onto a page; move, resize, restyle, undo; text is searchable and exports as real PDF text. Pressure from a stylus, simulated from speed for mouse and trackpad. Undo/redo, zoom and pan, vector storage.
- **Pages**: blank, ruled, grid, dotted, engineering or isometric paper, and templates (Cornell notes, to-do list, handwriting practice, music staff, daily and weekly planner) that adapt to the page size and export as vector PDF; A4, Letter, A5, square, widescreen or custom sizes, which can be saved for reuse; insert, duplicate, delete and reorder from the page strip.
- **PDF**: import (validated, copied; the original is never modified), view, zoom, draw, highlight that snaps to text lines, add blank pages between PDF pages, export with annotations.
- **Typed notes**: a small markdown dialect with live styling: headings, bold, italic, inline code, code blocks, bullet and numbered lists, links (⌘-click to open).
- **Search**: SQLite FTS5 across titles, folder names, note text, text boxes, PDF text and handwriting, with highlighted snippets. Accent-insensitive. Handwriting is read on the Mac by Apple's Vision framework in the background (nothing leaves the computer; can be turned off in Settings).
- **Export, print and backup**: Export… (⌘E) asks for the format — PDF, PNG or JPEG — and which pages (all, the current one, or a list like `1-3, 5`). PDFs are editable by default: they stay vector throughout (imported PDF pages are copied as they are, so their text stays selectable, with your ink on top); *Flatten pages* makes each page one picture instead. Pictures export at 72–300 dpi, several pages together in a `.zip`. Ink, text and images can be left out to get the clean original pages. Print… (⌘P) opens the system print panel. Also JSON, and Markdown for notes; full library backup and restore as a single `.papyrbackup` file.
- **Onboarding and help**: a four-step welcome tour on first launch (again from Help › Welcome to Papyr) that ends with New Notebook or Import; a Help window (Help menu, ⇧⌘?, or Help in the sidebar) with searchable topics on every feature; and a keyboard shortcut list (⌘/) shown with this computer's keys. On Windows, F1 and Ctrl+/ open them.
- **Updates**: Papyr › Check for Updates… (or Settings › Updates) asks GitHub Releases for a newer version and offers the download for this device; a quiet daily check shows “Update to …” in the sidebar. Someone on a beta is also offered newer betas.
- **Import**: Import… (⌘O) takes any number of files at once, with progress per file and a list of any that were left out and why: PDFs, pictures (several at once become one notebook, a page per picture, each page shaped like its picture) and Markdown or text files (each a note; a first-line `# Heading` becomes the title). In a notebook, Page › Insert Pictures as Pages… adds pictures as pages.
- **macOS menu bar**: File, Edit, Format, View, Page, Tools and Window menus with standard shortcuts; items enable only where they apply.
- **Sync between computers, without a server**: Settings › Library & Sync › Choose Folder… moves the library into a folder you pick — in iCloud Drive, Dropbox, OneDrive or any synced folder — and your sync service carries it to your other Macs and PCs (choose the same folder there). Papyr notices changes from other computers while it is open (and on launch): new, changed and deleted documents, folders, favourites and trash. A document open here that changes elsewhere updates in place when nothing is unsaved; if both sides changed it, both are kept (their new pages merge in; where the same page changed, yours is saved and theirs is in Version History). When a sync service itself keeps two copies of a file ("document 2.json", "conflicted copy"), Papyr shows the second as its own "… (conflicted copy)" document. Settings › Keep on This Computer… copies it back. If the folder is missing at launch (drive unplugged), a banner says so and offers Try Again.
- **Safety**: atomic writes, debounced autosave plus flush on blur and quit, corrupt-file quarantine, versioned on-disk formats.

- **iPad**: the same app on iPadOS 15 or later. Apple Pencil writes and fingers scroll, pinch to zoom and select (turn off "Draw with Apple Pencil only" to write with a finger; then two fingers scroll). Double-tap on Apple Pencil 2 and Pro follows the system setting (switch to the eraser, or back to the last tool). Press and hold opens the menus that right-click opens on the Mac. Printing, handwriting search, page text recognition and audio use the iPad's own services. Keep the library in iCloud Drive to share it with a Mac.

## Requirements

| Tool | Version used |
| --- | --- |
| Flutter | 3.47.9 (stable) |
| Dart | 3.13.7 |
| Xcode | 27.2 (macOS builds) |
| macOS | 12.0 or later to run |
| iPadOS | 15.0 or later to run (iPad only) |

The PDF engine (PDFium, through `pdfrx`) is downloaded automatically during the first build.

## Build and run

```bash
flutter pub get
```

```bash
dart run build_runner build --delete-conflicting-outputs
```

```bash
flutter run -d macos
```

```bash
flutter build macos --release
```

The release app is written to `build/macos/Build/Products/Release/Papyr.app`.

For iPad, open the iPad Simulator (or connect an iPad and pick a signing team in `ios/Runner.xcworkspace`), then:

```bash
flutter run -d ipad
```

The first iOS build takes ten minutes or so; later ones about a minute. Debug builds start slowly (10–20 s to the first frame); use `--release` on a device to judge speed.
If CocoaPods prints a locale warning, run `export LANG=en_US.UTF-8` first.

Ready-to-install builds (Mac .dmg, Windows installer, iPad .ipa) come from the GitHub Actions workflow in `.github/workflows/build.yml`; see [docs/RELEASING.md](docs/RELEASING.md) for running it, optional signing and installing.

The app icon (macOS, iPad and Windows sizes) is drawn by `tool/generate_app_icons.py` (needs Pillow); run `python3 tool/generate_app_icons.py` from the repository root after changing it. The 1024 px masters are in `assets/icon/`. The Mac installer window's background is drawn by `tool/generate_dmg_background.py` into `assets/dmg/` (run it on a Mac after changing it).

The `build_runner` step regenerates `lib/core/database/app_database.g.dart`; run it again after changing a table.

## Tests

```bash
flutter test
```

Performance scenarios (profile build, about 2 minutes, keep the window visible; results in `build/perf/`):

```bash
flutter drive --profile -d macos --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart
```

226 tests cover the library repository and search, the drawing engine (geometry, erasing, selection, undo, tiled rendering checked pixel by pixel against vector drawing, the laser pointer fading and leaving no ink), notebook and note sessions (autosave, page operations, persistence, corrupt files), paper templates (layout at every page size, settings persistence, labels exported as real PDF text), images and text boxes (file format, undo, moving and resizing, typing without triggering tool shortcuts, image import and clean-up, pasting and dropping at the pointer, copy and paste of selections across pages and notebooks, search, PDF export), onboarding and help (the welcome tour showing once and leading to New Notebook, searching help topics, the shortcut list), export choices (page lists, some pages as PDF, flattened PDFs with no selectable text, PNG and JPEG at a chosen resolution, several pages zipped, without annotations), imports (Markdown and text as searchable notes, pictures as a notebook with a page per picture, bad pictures leaving nothing behind), audio recording (ink linked to the recording, pauses not counted, play from ink, rename/delete, refused microphone), tabs (opening, cycling, closing, remembering pages, restoring), pages across documents (copy, move, extract, PDF pages appended to another document's PDF), image tools (crop geometry at every turn, rotation, the proportions lock, crop/rotate in PDF export), rich text (styles moving with edits, lists, styling a selection or a whole box, PDF export with bold and italic faces), hold to snap (lines, rectangles, triangles, circles and ellipses recognised from wobbly strokes, handwriting left alone, the hold timer) and the ruler (drawing along its edge at any angle, moving and turning it), colours and saved pens (adding, removing, limits, switching in one step, kept between launches, hex codes, picking through the toolbar), version history (versions taken around edits, thinning over time, restore with images and search text, restore as a copy, notes, restoring from the open editor), page navigation (bookmarks, links that survive page moves, Go to Page, the sidebar, PDF outline and links in exports), handwriting search (recognition cached per page, re-read after edits, startup catch-up, the on/off setting, deleted pages), markdown parsing and editing, backup round trip and zip-slip rejection, manifest versioning, PDF export (including a round trip through real PDFium that checks text survives and ink lands in place on normal and rotated pages) and highlight snapping, the menu bar (command routing, enabled states, and menu clicks sent through the platform channel), sync (two devices sharing a library folder: folders, favourites, trash, renames and deletions reaching the other, notes re-indexed when edited elsewhere, half-synced folders waited for; moving the library and back; a later local edit kept beside the synced one; iCloud, Dropbox and OneDrive conflict files becoming conflicted copies; an open notebook or note reloading changes from elsewhere, or merging them on save with the other version kept), the toolbar (one size for every tool, tools rising on a shortcut, Reduce Motion, dragging to edges and corners, hiding while the pen is down, small windows, opacity saved with the ink), library previews (drawn once for a document that has none), updates (version ordering, betas only for beta users, the installer for each platform, links outside the project ignored, once a day, silent when offline), the iPad input (Pencil double-tap switching tools, a second finger turning a fresh stroke into a pinch, press and hold opening a context menu), and widget tests that drive the real app shell (library, New Notebook dialog, opening the editor and drawing a stroke that reaches disk).

```bash
dart analyze
```

## Where data lives

The macOS app is sandboxed, so its data folder is:

```
~/Library/Containers/app.papyr.papyr/Data/Library/Application Support/app.papyr.papyr/
├── database/app.sqlite        library index, folders, settings, search index
├── documents/<id>/            one folder per document
│   ├── document.json          manifest: title, kind, pages, paper
│   ├── pages/<pageId>.json    vector ink per page
│   ├── source.pdf             imported PDF (copy, never modified)
│   ├── note.md                typed note text
│   ├── meta.json              folder, favourite, trash date
│   └── thumbnail.png
├── folders/<id>.json          name and parent of each folder
├── versions/  backups/  logs/papyr.log  tmp/
```

With a synced folder chosen in Settings, `documents/` and `folders/` live there instead (in a `Papyr Library` folder) and everything else stays on this computer. Settings › Library & Sync opens either folder. The document and folder files are the source of truth; the database is an index rebuilt from them (on launch, and when files change).

## Keyboard shortcuts (⌘ is Ctrl on Windows)

| Library | |
| --- | --- |
| ⌘N | New notebook |
| ⌥⌘N | New note |
| ⇧⌘N | New folder |
| ⌘O | Import PDF |
| ⌘F | Search |
| ⌘, | Settings |

| Editor | |
| --- | --- |
| P / B / H / E | Pen / pencil / highlighter / eraser |
| S / L / R | Marquee select / lasso / shapes |
| T | Text (click to add a box; Esc or click elsewhere to finish) |
| K | Laser pointer |
| ⇧⌘I | Insert image |
| ⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[ | Next / previous tab |
| ⌘W | Close the tab |
| ⌥⌘R | Start / stop recording |
| U (on the page) | Show or hide the ruler |
| 1–9 (on the page) | Switch to saved pen 1–9 |
| ⌥⌘G | Go to page |
| ⇧⌘B | Bookmark the current page |
| ⌘-click a linked text box | Go to the linked page |
| ⌘C / ⌘X (on the page) | Copy or cut the selection |
| ⌘V (on the page) | Paste a copied selection, images, or text as a text box, under the mouse |
| ⌘Z, ⇧⌘Z (Ctrl+Y on Windows) | Undo, redo |
| ⌘= ⌘- ⌘0 ⌘1 | Zoom in, out, fit width, actual size |
| ⌘+scroll or pinch | Zoom at the pointer |
| ⌘⏎ | Insert page |
| ⌘A, ⌘D, Delete, Esc | Select all, duplicate, delete, clear selection |
| PageUp / PageDown | Previous / next page |
| ⌘\ | Toggle page strip |
| ⌘S, ⌘E, ⌘P | Save now, export, print |
| ⌘O | Import PDFs, pictures, Markdown or text |
| ⌘/, ⇧⌘? | Keyboard shortcuts, Papyr Help |

| Notes | |
| --- | --- |
| ⌘B ⌘I ⌘K | Bold, italic, link |
| ⌥⌘1/2/3, ⌥⌘0 | Heading 1–3, body text |
| ⇧⌘8, ⇧⌘7 | Bullet list, numbered list |

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): decisions, module layout, storage formats, schema, drawing engine, risks, package audit.
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): measured numbers, the profiling pass, and how to reproduce them.
- [docs/ROADMAP.md](docs/ROADMAP.md): what is next and known limitations.
- [docs/RELEASING.md](docs/RELEASING.md): the GitHub Actions builds (Mac, Windows, iPad), signing secrets and installing.
