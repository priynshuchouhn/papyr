import 'package:flutter/material.dart';

import '../../core/services/platform_shortcuts.dart';

/// One keyboard shortcut for the help window.
class ShortcutEntry {
  const ShortcutEntry(this.keys, this.action);

  /// Keys for this platform, e.g. "⌘N" or "Ctrl+N".
  final String Function(PlatformShortcuts s) keys;
  final String action;
}

/// Shortcuts by where they work. Kept in step with the menus and README.
abstract final class ShortcutTable {
  static String _plain(PlatformShortcuts _, String keys) => keys;

  static final groups = <String, List<ShortcutEntry>>{
    'Library': [
      ShortcutEntry((s) => s.label('N'), 'New notebook'),
      ShortcutEntry((s) => s.label('N', alt: true), 'New note'),
      ShortcutEntry((s) => s.label('N', shift: true), 'New folder'),
      ShortcutEntry((s) => s.label('O'), 'Import PDFs, pictures, Markdown or text'),
      ShortcutEntry((s) => s.label('F'), 'Search'),
      ShortcutEntry((s) => s.label(','), 'Settings'),
    ],
    'Tools (on the page)': [
      ShortcutEntry((s) => _plain(s, 'P  B  H  E'), 'Pen, pencil, highlighter, eraser'),
      ShortcutEntry((s) => _plain(s, 'S  L  R'), 'Select, lasso, shapes'),
      ShortcutEntry((s) => _plain(s, 'T'), 'Text box'),
      ShortcutEntry((s) => _plain(s, 'K'), 'Laser pointer'),
      ShortcutEntry((s) => _plain(s, 'U'), 'Show or hide the ruler'),
      ShortcutEntry((s) => _plain(s, '1 – 9'), 'Saved pens'),
      ShortcutEntry((s) => _plain(s, 'Hold the pen still'), 'Snap a stroke into a line or shape'),
      ShortcutEntry((s) => _plain(s, s.isApple ? '⇧' : 'Shift'), 'While drawing a shape: keep it straight or even'),
    ],
    'Notebook': [
      ShortcutEntry((s) => s.label('Z'), 'Undo'),
      ShortcutEntry((s) => s.isApple ? s.label('Z', shift: true) : 'Ctrl+Y', 'Redo'),
      ShortcutEntry((s) => '${s.label('C')}  ${s.label('X')}  ${s.label('V')}', 'Copy, cut, paste (under the pointer)'),
      ShortcutEntry((s) => '${s.label('A')}  ${s.label('D')}', 'Select all, duplicate'),
      ShortcutEntry((s) => _plain(s, 'Delete  Esc'), 'Delete, clear the selection'),
      ShortcutEntry((s) => s.label('⏎'), 'Add a page'),
      ShortcutEntry((s) => s.label('I', shift: true), 'Insert an image'),
      ShortcutEntry((s) => s.label('G', alt: true), 'Go to page'),
      ShortcutEntry((s) => s.label('B', shift: true), 'Bookmark this page'),
      ShortcutEntry((s) => _plain(s, 'PageUp  PageDown'), 'Previous, next page'),
      ShortcutEntry((s) => '${s.label('=')}  ${s.label('-')}', 'Zoom in, out'),
      ShortcutEntry((s) => '${s.label('0')}  ${s.label('1')}', 'Fit width, actual size'),
      ShortcutEntry((s) => s.label('\\'), 'Show or hide the page list'),
      ShortcutEntry((s) => s.label('R', alt: true), 'Start or stop recording audio'),
      ShortcutEntry((s) => '${s.label('E')}  ${s.label('P')}', 'Export, print'),
    ],
    'Text boxes and notes': [
      ShortcutEntry((s) => '${s.label('B')}  ${s.label('I')}  ${s.label('U')}', 'Bold, italic, underline'),
      ShortcutEntry((s) => s.label('X', shift: true), 'Strikethrough'),
      ShortcutEntry((s) => '${s.label('8', shift: true)}  ${s.label('7', shift: true)}', 'Bulleted, numbered list'),
      ShortcutEntry((s) => s.label('K'), 'Link (notes)'),
      ShortcutEntry((s) => '${s.label('1', alt: true)} – ${s.label('3', alt: true)}', 'Headings (notes)'),
    ],
    'Tabs and windows': [
      ShortcutEntry((s) => s.isApple ? '⌃Tab  ⌃⇧Tab' : 'Ctrl+Tab  Ctrl+Shift+Tab', 'Next, previous tab'),
      ShortcutEntry((s) => s.label('W'), 'Close the tab'),
      ShortcutEntry((s) => s.label('S'), 'Save now'),
      ShortcutEntry((s) => s.label('/'), 'Keyboard shortcuts'),
    ],
  };
}

/// A help page: a title, an icon and some paragraphs and lists.
class HelpTopic {
  const HelpTopic(this.id, this.title, this.icon, this.blocks);
  final String id;
  final String title;
  final IconData icon;
  final List<HelpBlock> blocks;

  /// All the words of the topic, for searching.
  String get searchText => [
    title,
    for (final b in blocks)
      ...switch (b) {
        HelpText(:final text) => [text],
        HelpList(:final items) => items,
      },
  ].join(' ').toLowerCase();
}

sealed class HelpBlock {
  const HelpBlock();
}

class HelpText extends HelpBlock {
  const HelpText(this.text, {this.heading = false});
  final String text;
  final bool heading;
}

class HelpList extends HelpBlock {
  const HelpList(this.items);
  final List<String> items;
}

/// The help pages. `shortcuts` is drawn from [ShortcutTable].
abstract final class HelpTopics {
  static const shortcutsId = 'shortcuts';

  static const all = <HelpTopic>[
    HelpTopic('start', 'Getting started', Icons.auto_stories_outlined, [
      HelpText(
        'Papyr keeps notebooks, notes and PDFs on this device, or in a synced folder you choose. Papyr sends your notes '
        'nowhere, and there is no account. The only thing it asks the internet is whether a newer version exists '
        '(Settings › Updates; you can turn that off).',
      ),
      HelpText('Make something', heading: true),
      HelpList([
        'New Notebook (⌘N) — handwritten pages on paper or a template you choose.',
        'New Note (⌥⌘N) — typed text with headings, lists and links.',
        'Import (⌘O) — PDFs to read and annotate, pictures as notebook pages, Markdown or text files as notes.',
      ]),
      HelpText('Find it again', heading: true),
      HelpList([
        'Folders, favourites and the Recent list in the sidebar.',
        'Search (⌘F) looks through titles, typed text, PDF text and — once it has been read — your handwriting.',
        'Open documents stay in tabs across the top of the editor.',
      ]),
      HelpText('Everything saves by itself as you work. Save Now (⌘S) is there for peace of mind.'),
    ]),
    HelpTopic('writing', 'Writing and drawing', Icons.edit_outlined, [
      HelpText('Pick a tool from the floating bar, or press its letter while the page has focus.'),
      HelpText('The toolbar', heading: true),
      HelpList([
        'Click the tool in use again for its thickness, opacity and saved pens (or the eraser’s size and mode).',
        '“…” holds Select, Shapes and Text, and where the bar sits.',
        'Drag the bar to any edge of the window. Drag it into a corner, or press the arrow at its end, to shrink it to a small button showing the tool in use; click the button to open it again.',
        'The bar fades away while you write and returns a moment after you stop, so it is never in the way of the page or of a screen recording. Turn “Hide while writing” off under “…” to keep it in view.',
      ]),
      HelpList([
        'Pen, pencil and highlighter respond to stylus pressure; with a mouse or trackpad, speed stands in for it.',
        'Highlighter strokes over PDF text snap to the lines of text.',
        'Eraser removes whole strokes, or just the part you touch (click the eraser again to switch).',
        'Hold the pen still at the end of a stroke to turn it into a straight line, rectangle, triangle, circle or ellipse.',
        'Shapes tool: drag out lines, arrows, rectangles and ellipses; ⇧ keeps them straight or even.',
        'Ruler (U): lines drawn near its edge follow it. Drag the middle to move it, the ends to turn it.',
        'Laser pointer (K): a glowing trail for presenting that fades away and is never saved.',
      ]),
      HelpText('Colours and saved pens', heading: true),
      HelpList([
        'The colour wheel opens a mixer with any colour and hex codes.',
        'Save the current pen, colour and width as a preset, then switch with 1–9.',
      ]),
    ]),
    HelpTopic('selecting', 'Selecting and editing', Icons.highlight_alt, [
      HelpList([
        'Select (S) clicks or drags a box; Lasso (L) draws around ink, images and text.',
        'Drag a selection to move it, its handles to resize. Recolour, duplicate or delete it from the small bar that appears beside it.',
        'Copy, cut and paste work between pages and notebooks; other apps receive a picture.',
        'Paste or drop pictures straight onto a page. Pasted text becomes a text box.',
        'Undo and redo (⌘Z, ⇧⌘Z) cover every change on the page.',
      ]),
      HelpText('Text boxes', heading: true),
      HelpList([
        'Text tool (T): click to add a box, type, then Esc or click elsewhere.',
        'Bold, italic, underline, strikethrough, colours and lists — for the selected words, or the whole box when the box is selected.',
        'Link a box to another page; ⌘-click follows it.',
      ]),
      HelpText('Pictures', heading: true),
      HelpList([
        'Crop, rotate, and lock or unlock proportions from the bar beside a selected picture.',
        'The whole picture is kept, so a crop can be undone or widened later.',
      ]),
    ]),
    HelpTopic('pages', 'Pages and documents', Icons.layers_outlined, [
      HelpList([
        'The page list (⌘\\) shows previews; right-click a page (press and hold on iPad) to move it up or down, duplicate or delete it.',
        'Paper and templates: ruled, grid, dotted, Cornell notes, planners, music staff and more — for one page or all.',
        'Bookmarks (⇧⌘B) and Go to Page (⌥⌘G). Imported PDFs show their own table of contents.',
        'Move or copy pages to another notebook, or into a new one, from the Page menu or a page’s right-click (press-and-hold) menu.',
        'Insert pages from another notebook, a whole PDF, or pictures as pages.',
      ]),
    ]),
    HelpTopic('audio', 'Recording audio', Icons.mic_none, [
      HelpText(
        'Record a lecture or meeting into a notebook with the microphone button or ⌥⌘R. The first time, macOS asks whether Papyr may use the microphone.',
      ),
      HelpList([
        'Pause and resume from the red recording pill; Stop keeps the recording with the notebook.',
        'Everything you write while recording is linked to that moment. Select it and press ▶ to hear what was being said just before.',
        'The recordings button lists every recording to play, rename or delete.',
        'Leaving the notebook stops and keeps a recording that is still running.',
      ]),
    ]),
    HelpTopic('export', 'Export, print and share', Icons.ios_share, [
      HelpList([
        'Export (⌘E): PDF, PNG or JPEG; all pages, the current one, or a list such as 1-3, 5.',
        'Editable PDFs keep ink as vector drawing and PDF text selectable. Flattened PDFs turn each page into one picture.',
        'Leave out ink, text and images to get the clean original pages.',
        'Print (⌘P) opens the system print panel, where you can also choose pages or save as PDF.',
        'Notes also export as Markdown, and anything as JSON.',
      ]),
    ]),
    HelpTopic('sync', 'Using several devices', Icons.sync, [
      HelpText(
        'Papyr has no server and no account. To use the same library on several devices, keep it in a folder '
        'your sync service already copies between them: iCloud Drive, Dropbox, OneDrive or similar.',
      ),
      HelpList([
        'Settings › Library & Sync › Choose Folder… and pick a folder in, for example, iCloud Drive. Papyr copies '
            'your library into a “Papyr Library” folder there.',
        'On the other device, choose the same folder. Its documents join the library already there.',
        'While Papyr is open it picks up notebooks, notes, folders, favourites and the trash from the other '
            'devices by itself; Check Now looks straight away.',
        'Version history, settings and the search index stay on each device.',
      ]),
      HelpText('When two devices change the same thing', heading: true),
      HelpList([
        'A document open here updates when it was changed elsewhere and nothing here is unsaved.',
        'If both changed it, both are kept: new pages from the other device are added, and where you both '
            'changed a page, yours is saved and theirs is in Version History.',
        'If the sync service itself kept two copies, the second shows as “… (conflicted copy)”. Keep the one you want '
            'and move the other to the trash.',
      ]),
      HelpText('To stop syncing, Settings › Keep on This Device… copies the library back here.'),
    ]),
    HelpTopic('safety', 'Versions, backups and your data', Icons.history, [
      HelpList([
        'Version History (File menu) keeps earlier versions of each document as you work. Restore one, or keep it as a copy.',
        'Deleted documents go to Trash first and can be put back.',
        'Create Backup saves the whole library as one .papyrbackup file; Restore from Backup brings it back.',
        'Your library lives in Papyr’s folder in your user Library (Settings shows where). Audio, pictures and pages are ordinary files inside it.',
      ]),
    ]),
    HelpTopic(shortcutsId, 'Keyboard shortcuts', Icons.keyboard_outlined, []),
  ];
}
