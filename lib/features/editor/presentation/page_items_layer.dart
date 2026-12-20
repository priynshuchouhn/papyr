import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/tokens.dart';
import '../../drawing/controller/drawing_controller.dart';
import '../../drawing/model/page_ink.dart';
import '../../drawing/model/image_crop.dart';
import '../../drawing/model/page_item.dart';

/// Images and text boxes of one page, drawn below the ink. Takes no input:
/// the page's pointer handling selects, moves and resizes items.
class PageItemsLayer extends StatelessWidget {
  const PageItemsLayer({super.key, required this.ink, required this.zoom, required this.assetFile, this.controller});

  final PageInk ink;
  final double zoom;
  final File Function(String asset) assetFile;

  /// Null for page thumbnails: no drag previews or editing.
  final DrawingController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: Listenable.merge([ink, if (c != null) c.live.itemPreview]),
        builder: (context, _) {
          final items = ink.items;
          if (items.isEmpty) return const SizedBox.shrink();
          final live = c?.live;
          final editingId = c?.editing?.item.id;
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (final item in items)
                if (item.id != editingId) _place(context, _preview(item, live)),
            ],
          );
        },
      ),
    );
  }

  /// The item as it looks during a drag or resize.
  PageItem _preview(PageItem item, LiveInk? live) {
    if (live == null) return item;
    if (live.resizingItem == item.id && live.resizeRect != null) return item.resized(live.resizeRect!);
    if (live.movingItems.contains(item.id) && live.moveDelta != Offset.zero) return item.translated(live.moveDelta);
    return item;
  }

  Widget _place(BuildContext context, PageItem item) => switch (item) {
    ImageItem() => Positioned.fromRect(
      key: ValueKey(item.id),
      rect: _scale(item.rect),
      child: _CroppedImage(item: item, zoom: zoom, file: assetFile(item.asset)),
    ),
    TextItem() => Positioned(
      key: ValueKey(item.id),
      left: item.origin.dx * zoom,
      top: item.origin.dy * zoom,
      width: item.width * zoom,
      child: Text.rich(item.span(scaledTextStyle(item, zoom)), textScaler: TextScaler.noScaling),
    ),
  };

  Rect _scale(Rect r) => Rect.fromLTRB(r.left * zoom, r.top * zoom, r.right * zoom, r.bottom * zoom);
}

/// A text box's style at [zoom]. Shared by display and editing so text does
/// not shift when editing starts.
TextStyle scaledTextStyle(TextItem item, double zoom) => TextStyle(
  fontSize: item.fontSize * zoom,
  color: Color(item.color),
  height: TextItem.lineHeight,
  // Links to pages are underlined, like links anywhere.
  decoration: item.link == null ? null : TextDecoration.underline,
  decorationColor: Color(item.color).withValues(alpha: 0.6),
);

/// An image item's picture, cropped and turned to fill its rect.
class _CroppedImage extends StatelessWidget {
  const _CroppedImage({required this.item, required this.zoom, required this.file});
  final ImageItem item;
  final double zoom;
  final File file;

  @override
  Widget build(BuildContext context) {
    final size = item.unturnedSize * zoom;
    final crop = item.crop;
    final full = Size(size.width / crop.width, size.height / crop.height);
    final picture = _PageImage(file: file, displayWidth: full.width);
    final Widget shown = item.isCropped
        ? ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: full.width,
              maxWidth: full.width,
              minHeight: full.height,
              maxHeight: full.height,
              child: Transform.translate(
                offset: Offset(-crop.left * full.width, -crop.top * full.height),
                child: picture,
              ),
            ),
          )
        : picture;
    return item.quarterTurns == 0 ? shown : RotatedBox(quarterTurns: item.quarterTurns, child: shown);
  }
}

class _PageImage extends StatelessWidget {
  const _PageImage({required this.file, required this.displayWidth});
  final File file;
  final double displayWidth;

  /// Decode width in pixels, rounded up to a power of two so zooming
  /// re-decodes rarely and nearby zoom levels share one cached image.
  static int decodeWidth(double displayPixels) {
    final target = displayPixels.clamp(64, 4096);
    return math.pow(2, (math.log(target) / math.ln2).ceil()).toInt();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.file(
      file,
      fit: BoxFit.fill,
      cacheWidth: decodeWidth(displayWidth * dpr),
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => ColoredBox(
        color: const Color(0x11000000),
        child: Center(child: Icon(Icons.broken_image_outlined, color: context.colors.textTertiary)),
      ),
    );
  }
}

/// The text field shown over a text box while it is being typed into. It
/// sits above the ink so it can take clicks and keyboard focus.
class TextBoxEditor extends StatefulWidget {
  final Size canvasSize;
  const TextBoxEditor({
    super.key,
    required this.canvasSize,
    required this.controller,
    required this.pageId,
    required this.zoom,
  });

  final DrawingController controller;
  final String pageId;
  final double zoom;

  @override
  State<TextBoxEditor> createState() => _TextBoxEditorState();
}

/// Shows the box's styles while it is being edited.
class _RichController extends TextEditingController {
  _RichController(this.drawing, {super.text});
  final DrawingController drawing;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final e = drawing.editing;
    if (e == null || e.text != text || value.composing.isValid) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    return RichRuns.span(text, e.runs, style ?? const TextStyle());
  }
}

class _TextBoxEditorState extends State<TextBoxEditor> {
  _RichController? _text;
  final _focus = FocusNode(debugLabel: 'Text box');
  String? _itemId;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_sync);
    _focus.addListener(_onFocus);
    _sync();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _focus.removeListener(_onFocus);
    // Leaving the page (scrolling it away, closing the editor) ends editing.
    if (_itemId != null && widget.controller.editing?.item.id == _itemId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.controller.finishTextEdit());
    }
    _text?.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _sync() {
    final e = widget.controller.editing;
    final mine = e != null && e.pageId == widget.pageId ? e : null;
    if (mine?.item.id != _itemId) {
      _itemId = mine?.item.id;
      _text?.dispose();
      _text = mine == null ? null : (_RichController(widget.controller, text: mine.text)..addListener(_onTyped));
      _revision = mine?.revision ?? 0;
      if (mine != null) {
        _text!.selection = TextSelection.collapsed(offset: mine.text.length);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      }
    }
    // Lists changed the text from outside: take it over.
    if (mine != null && mine.revision != _revision) {
      _revision = mine.revision;
      final sel = mine.selection.isValid ? mine.selection : TextSelection.collapsed(offset: mine.text.length);
      _text!.value = TextEditingValue(text: mine.text, selection: sel);
    }
    if (mounted) setState(() {});
  }

  void _onTyped() {
    final text = _text!;
    widget.controller.updateEditingText(text.text, text.selection);
    setState(() {}); // the box grows with the text
  }

  void _onFocus() {
    // Clicking elsewhere (another app control, the canvas) ends editing.
    if (!_focus.hasFocus && _itemId != null && widget.controller.editing?.item.id == _itemId) {
      widget.controller.finishTextEdit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.controller.editing;
    final text = _text;
    if (e == null || e.pageId != widget.pageId || text == null) return const SizedBox.shrink();
    final item = e.item;
    final z = widget.zoom;
    final c = context.colors;
    final barWidth = math.min(_FormatBar.width, widget.canvasSize.width);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          // Padding plus the 1px border sit outside the text, so it wraps
          // exactly as it does on the page.
          left: item.origin.dx * z - 5,
          top: item.origin.dy * z - 4,
          width: item.width * z + 10,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: c.accent.withValues(alpha: 0.7)),
              borderRadius: BorderRadius.circular(3),
              color: const Color(0x0A000000),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              // Text keys (⌘A, ⌘Z, arrows…) go to the field, not to the
              // editor's page-level shortcuts above it.
              child: DefaultTextEditingShortcuts(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () => _focus.unfocus(),
                    const SingleActivator(LogicalKeyboardKey.enter, meta: true): () => _focus.unfocus(),
                    const SingleActivator(LogicalKeyboardKey.enter, control: true): () => _focus.unfocus(),
                    // On macOS the Format menu handles these.
                    if (defaultTargetPlatform != TargetPlatform.macOS) ...{
                      const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
                          widget.controller.toggleMark(TextMark.bold),
                      const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
                          widget.controller.toggleMark(TextMark.italic),
                      const SingleActivator(LogicalKeyboardKey.keyU, control: true): () =>
                          widget.controller.toggleMark(TextMark.underline),
                    },
                  },
                  child: TextField(
                    controller: text,
                    focusNode: _focus,
                    maxLines: null,
                    style: scaledTextStyle(item, z),
                    cursorColor: c.accent,
                    // Every border and padding set: the app's input theme
                    // must not add a frame or take width from the text.
                    decoration: InputDecoration(
                      isCollapsed: true,
                      contentPadding: EdgeInsets.zero,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hoverColor: Colors.transparent,
                      hintText: 'Type here',
                      hintStyle: scaledTextStyle(item, z).copyWith(color: c.textTertiary),
                    ),
                    textCapitalization: TextCapitalization.sentences,
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          width: barWidth,
          left: (item.origin.dx * z - 5).clamp(0.0, widget.canvasSize.width - barWidth),
          // Above the box, or below it when the box is at the top of the page.
          top: item.origin.dy * z >= 40 ? item.origin.dy * z - 36 : (item.origin.dy + item.height) * z + 8,
          child: TextFieldTapRegion(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _FormatBar(
                drawing: widget.controller,
                onMove: (details) => widget.controller.moveEditingText(details.delta / z, widget.canvasSize / z),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Bold, italic, underline, strikethrough and lists, just above the box
/// being edited. Buttons never take focus from the text.
class _FormatBar extends StatelessWidget {
  const _FormatBar({required this.drawing, required this.onMove});
  static const width = 8 * 26.0 + 7 + 4;
  final GestureDragUpdateCallback onMove;
  final DrawingController drawing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget mark(TextMark m, IconData icon, String tip) =>
        _FormatButton(icon: icon, tooltip: tip, on: drawing.markActive(m), onTap: () => drawing.toggleMark(m));
    return Material(
      color: c.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(7),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: 'Drag to move text',
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanUpdate: onMove,
                  child: SizedBox(
                    width: 26,
                    height: 24,
                    child: Icon(Icons.open_with, size: 16, color: c.textSecondary),
                  ),
                ),
              ),
            ),
            mark(TextMark.bold, Icons.format_bold, 'Bold  (⌘B)'),
            mark(TextMark.italic, Icons.format_italic, 'Italic  (⌘I)'),
            mark(TextMark.underline, Icons.format_underlined, 'Underline  (⌘U)'),
            mark(TextMark.strike, Icons.format_strikethrough, 'Strikethrough  (⇧⌘X)'),
            Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 3), color: c.border),
            _FormatButton(
              icon: Icons.format_list_bulleted,
              tooltip: 'Bulleted list  (⇧⌘8)',
              onTap: () => drawing.toggleList(numbered: false),
            ),
            _FormatButton(
              icon: Icons.format_list_numbered,
              tooltip: 'Numbered list  (⇧⌘7)',
              onTap: () => drawing.toggleList(numbered: true),
            ),
            _FormatButton(icon: Icons.delete_outline, tooltip: 'Delete text box', onTap: drawing.deleteEditingText),
          ],
        ),
      ),
    );
  }
}

class _FormatButton extends StatelessWidget {
  const _FormatButton({required this.icon, required this.tooltip, required this.onTap, this.on = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: tooltip,
      child: ExcludeFocus(
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(5),
          onTap: onTap,
          child: Container(
            width: 26,
            height: 24,
            decoration: BoxDecoration(
              color: on ? c.accent.withValues(alpha: 0.16) : null,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(icon, size: 16, color: on ? c.accent : c.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// While an image is being cropped: the whole picture, dimmed outside the
/// part being kept, with handles. Drags are handled by the controller.
class ImageCropOverlay extends StatelessWidget {
  const ImageCropOverlay({
    super.key,
    required this.controller,
    required this.pageId,
    required this.zoom,
    required this.assetFile,
  });

  final DrawingController controller;
  final String pageId;
  final double zoom;
  final File Function(String asset) assetFile;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final crop = controller.cropping;
          if (crop == null || crop.pageId != pageId) return const SizedBox.shrink();
          final full = crop.fullRect;
          final image = crop.original;
          final unturned = image.quarterTurns.isOdd ? Size(full.height, full.width) : full.size;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: full.left * zoom,
                top: full.top * zoom,
                width: full.width * zoom,
                height: full.height * zoom,
                child: RotatedBox(
                  quarterTurns: image.quarterTurns,
                  child: _PageImage(file: assetFile(image.asset), displayWidth: unturned.width * zoom),
                ),
              ),
              Positioned.fill(
                child: CustomPaint(
                  painter: _CropPainter(crop: crop, zoom: zoom, accent: context.colors.accent),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter({required this.crop, required this.zoom, required this.accent});
  final ImageCrop crop;
  final double zoom;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    Rect z(Rect r) => Rect.fromLTRB(r.left * zoom, r.top * zoom, r.right * zoom, r.bottom * zoom);
    final full = z(crop.fullRect), kept = z(crop.cropRect);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(full), Path()..addRect(kept)),
      Paint()..color = const Color(0x99000000),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.white
      ..strokeWidth = 1.5;
    canvas.drawRect(kept, line);
    // Rule-of-thirds guides.
    final guide = Paint()
      ..color = const Color(0x88FFFFFF)
      ..strokeWidth = 0.75;
    for (var i = 1; i < 3; i++) {
      final x = kept.left + kept.width * i / 3, y = kept.top + kept.height * i / 3;
      canvas
        ..drawLine(Offset(x, kept.top), Offset(x, kept.bottom), guide)
        ..drawLine(Offset(kept.left, y), Offset(kept.right, y), guide);
    }
    for (final h in ImageCrop.handles) {
      final p = crop.handlePosition(h) * zoom;
      final corner = h.$1 != 0 && h.$2 != 0;
      final r = corner ? 5.5 : 4.5;
      canvas
        ..drawCircle(p, r + 1.5, Paint()..color = const Color(0x55000000))
        ..drawCircle(p, r, Paint()..color = Colors.white)
        ..drawCircle(p, r - 2, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => true;
}
