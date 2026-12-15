import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:pdf/pdf.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../../core/models/page_spec.dart';
import '../drawing/geometry/stroke_outliner.dart';
import '../drawing/model/page_item.dart' show TextLine, TextMarks, TextSegment;
import '../drawing/model/stroke.dart';
import '../drawing/render/paper_geometry.dart';

/// Everything needed to write one page. Plain data so it can be sent to an
/// isolate.
class ExportPage {
  const ExportPage({
    required this.spec,
    required this.strokes,
    this.images = const [],
    this.texts = const [],
    this.jpegBackground,
    this.inkOnly = false,
  });
  final PageSpec spec;
  final List<Stroke> strokes;

  /// Images and text boxes, in drawing order (images first, then text, all
  /// below the ink).
  final List<ExportImage> images;
  final List<ExportText> texts;

  /// Rasterised PDF page, for the image-based fallback export.
  final Uint8List? jpegBackground;

  /// Draw only the ink on a transparent page; the original PDF page is
  /// placed underneath later by [PdfOverlayMerger].
  final bool inkOnly;
}

/// An image placed on a page; [asset] keys into the builder's asset bytes so
/// an image used on many pages is embedded once.
class ExportImage {
  const ExportImage(this.asset, this.rect, {this.crop = const Rect.fromLTRB(0, 0, 1, 1), this.quarterTurns = 0});
  final String asset;
  final Rect rect;

  /// The part of the picture shown, as fractions of its size.
  final Rect crop;

  /// Clockwise quarter turns.
  final int quarterTurns;
}

/// A text box, already broken into lines the way the screen shows it.
class ExportText {
  const ExportText({
    required this.origin,
    required this.lines,
    required this.fontSize,
    required this.color,
    this.width = 0,
    this.link,
  });
  final Offset origin;
  final List<TextLine> lines;
  final double fontSize;
  final int color;

  /// Box width, for the clickable area of a [link].
  final double width;

  /// Id of the page this box links to.
  final String? link;
}

/// Builds the output PDF with vector paper and vector ink. Runs in an isolate.
abstract final class PdfDocumentBuilder {
  static const _paper = PdfColor.fromInt(0xFFFFFEFB);
  static const _dot = PdfColor.fromInt(0xFFBFC6D4);
  static const _label = PdfColor.fromInt(0xFF98A1B3);
  static const _paperInk = {
    PaperInk.line: PdfColor.fromInt(0xFFD9DEE8),
    PaperInk.faint: PdfColor.fromInt(0xFFE9ECF2),
    PaperInk.strong: PdfColor.fromInt(0xFFAEB6C6),
    PaperInk.margin: PdfColor.fromInt(0xFFF0C9C9),
  };

  /// [assets] holds the bytes of every image used; [font] is a TrueType font
  /// for text boxes (Helvetica, Latin-1 only, when null).
  static Future<Uint8List> build(
    List<ExportPage> pages, {
    required String title,
    Map<String, Uint8List> assets = const {},
    Uint8List? font,
    Map<String, Uint8List> styledFonts = const {},
  }) async {
    final doc = PdfDocument();
    final images = <String, PdfImage?>{};
    _TextFonts? textFont;
    final pdfPages = <String, PdfPage>{};
    for (final page in pages) {
      final w = page.spec.width, h = page.spec.height;
      final pdfPage = PdfPage(doc, pageFormat: PdfPageFormat(w, h));
      pdfPages[page.spec.id] = pdfPage;
      final g = pdfPage.getGraphics();
      final jpeg = page.jpegBackground;
      if (page.inkOnly) {
        // Transparent: the original page shows through.
      } else if (jpeg != null) {
        g.drawImage(PdfImage.jpeg(doc, image: jpeg), 0, 0, w, h);
      } else {
        _paperBackground(doc, g, page.spec);
      }
      for (final item in page.images) {
        final image = images.putIfAbsent(item.asset, () => _image(doc, item.asset, assets[item.asset]));
        if (image == null) continue;
        _placeImage(g, image, item, h);
      }
      if (page.texts.isNotEmpty) {
        textFont ??= _TextFonts(doc, font, styledFonts);
        for (final t in page.texts) {
          _text(g, textFont, t, h);
        }
      }
      for (final s in page.strokes.where((s) => s.tool == StrokeTool.highlighter)) {
        _stroke(g, s, h);
      }
      for (final s in page.strokes.where((s) => s.tool != StrokeTool.highlighter)) {
        _stroke(g, s, h);
      }
    }
    _navigation(doc, pages, pdfPages);
    return doc.save();
  }

  /// Bookmarks become the PDF's outline; page links become clickable links.
  static void _navigation(PdfDocument doc, List<ExportPage> pages, Map<String, PdfPage> pdfPages) {
    for (final page in pages) {
      final name = page.spec.bookmark;
      if (name != null) doc.outline.add(PdfOutline(doc, title: name, dest: pdfPages[page.spec.id]));
    }
    final linked = {
      for (final p in pages)
        for (final t in p.texts)
          if (t.link != null && pdfPages.containsKey(t.link)) t.link!,
    };
    for (final id in linked) {
      doc.pdfNames.addDest(destName(id), pdfPages[id]!);
    }
    for (final page in pages) {
      final h = page.spec.height;
      for (final t in page.texts) {
        if (t.link == null || !linked.contains(t.link) || t.lines.isEmpty) continue;
        final bottom = t.origin.dy + t.lines.last.baseline + t.fontSize * 0.3;
        PdfAnnot(
          pdfPages[page.spec.id]!,
          PdfAnnotNamedLink(
            rect: PdfRect(t.origin.dx, h - bottom, t.width, bottom - t.origin.dy),
            dest: destName(t.link!),
          ),
        );
      }
    }
  }

  static String destName(String pageId) => 'page-$pageId';

  static PdfImage? _image(PdfDocument doc, String asset, Uint8List? bytes) {
    if (bytes == null) return null;
    try {
      final lower = asset.toLowerCase();
      return lower.endsWith('.jpg') || lower.endsWith('.jpeg')
          ? PdfImage.jpeg(doc, image: bytes)
          : PdfImage.file(doc, bytes: bytes);
    } catch (_) {
      return null; // an unreadable image is left out rather than failing the export
    }
  }

  /// Draws an image cropped and turned into its rect. PDF space has y up,
  /// so a clockwise turn on the page is an anticlockwise one here.
  static void _placeImage(PdfGraphics g, PdfImage image, ExportImage item, double pageHeight) {
    final r = item.rect;
    final crop = item.crop;
    if (item.quarterTurns % 4 == 0 && crop == const Rect.fromLTRB(0, 0, 1, 1)) {
      g.drawImage(image, r.left, pageHeight - r.bottom, r.width, r.height);
      return;
    }
    final odd = item.quarterTurns.isOdd;
    final w = odd ? r.height : r.width, h = odd ? r.width : r.height;
    final fullW = w / crop.width, fullH = h / crop.height;
    g
      ..saveContext()
      ..setTransform(
        Matrix4.identity()
          ..translateByDouble(r.center.dx, pageHeight - r.center.dy, 0, 1)
          ..rotateZ(-item.quarterTurns * math.pi / 2),
      )
      ..drawRect(-w / 2, -h / 2, w, h)
      ..clipPath()
      ..drawImage(image, -w / 2 - crop.left * fullW, h / 2 + crop.top * fullH - fullH, fullW, fullH)
      ..restoreContext();
  }

  static void _text(PdfGraphics g, _TextFonts fonts, ExportText t, double h) {
    for (final line in t.lines) {
      if (line.text.isEmpty) continue;
      final y = h - (t.origin.dy + line.baseline);
      final segments = line.segments.isEmpty ? [TextSegment(line.text, line.left, 0, TextMarks.plain)] : line.segments;
      for (final seg in segments) {
        final m = seg.marks;
        final font = fonts.of(bold: m.bold, italic: m.italic);
        final color = PdfColor.fromInt((m.color ?? t.color) | 0xFF000000);
        final text = font is PdfTtfFont ? seg.text : _latin1(seg.text);
        final x = t.origin.dx + seg.left;
        g
          ..setFillColor(color)
          ..drawString(font, t.fontSize, text, x, y);
        if (!m.underline && !m.strike) continue;
        final width = seg.width > 0 ? seg.width : font.stringMetrics(text).advanceWidth * t.fontSize;
        final thickness = math.max(0.5, t.fontSize / 16);
        g
          ..setStrokeColor(color)
          ..setLineWidth(thickness);
        if (m.underline) {
          g
            ..moveTo(x, y - t.fontSize * 0.12)
            ..lineTo(x + width, y - t.fontSize * 0.12)
            ..strokePath();
        }
        if (m.strike) {
          g
            ..moveTo(x, y + t.fontSize * 0.3)
            ..lineTo(x + width, y + t.fontSize * 0.3)
            ..strokePath();
        }
      }
    }
  }

  /// The built-in fonts only cover Latin-1.
  static String _latin1(String s) => String.fromCharCodes(s.runes.map((r) => r < 256 ? r : 0x3F));

  static void _paperBackground(PdfDocument doc, PdfGraphics g, PageSpec spec) {
    final w = spec.width, h = spec.height;
    g
      ..setFillColor(_paper)
      ..drawRect(0, 0, w, h)
      ..fillPath();
    final geo = PaperGeometry.of(Size(w, h), spec.background);
    // One path per kind of line, stroked once.
    for (final ink in PaperInk.values) {
      final lines = geo.lines.where((l) => l.ink == ink).toList();
      if (lines.isEmpty) continue;
      g
        ..setStrokeColor(_paperInk[ink]!)
        ..setLineWidth(ink == PaperInk.strong ? 0.7 : 0.5);
      for (final l in lines) {
        g
          ..moveTo(l.a.dx, h - l.a.dy)
          ..lineTo(l.b.dx, h - l.b.dy);
      }
      g.strokePath();
    }
    if (geo.dots.isNotEmpty) {
      g.setFillColor(_dot);
      for (final d in geo.dots) {
        g.drawEllipse(d.dx, h - d.dy, 0.8, 0.8);
      }
      g.fillPath();
    }
    if (geo.labels.isNotEmpty) {
      final font = PdfFont.helvetica(doc);
      g.setFillColor(_label);
      for (final l in geo.labels) {
        // drawString takes the baseline; labels are positioned by their top.
        g.drawString(font, l.size, l.text, l.at.dx, h - l.at.dy - l.size * 0.8);
      }
    }
  }

  static void _stroke(PdfGraphics g, Stroke s, double pageHeight) {
    final style = ToolStyle.of(s);
    final color = PdfColor.fromInt(s.color | 0xFF000000);
    g.saveContext();
    if (style.opacity < 1) g.setGraphicState(PdfGraphicState(opacity: style.opacity));
    StrokeOutliner.emit(_PdfPathSink(g, pageHeight), s.points, width: s.width, style: style);
    if (style.mode == StrokeRenderMode.outline) {
      g
        ..setFillColor(color)
        ..fillPath();
    } else {
      g
        ..setStrokeColor(color)
        ..setLineWidth(s.width)
        ..setLineCap(switch (style.cap.name) {
          'butt' => PdfLineCap.butt,
          'square' => PdfLineCap.square,
          _ => PdfLineCap.round,
        })
        ..setLineJoin(PdfLineJoin.round)
        ..strokePath();
    }
    g.restoreContext();
  }
}

/// Writes path geometry into PDF graphics, flipping to PDF's bottom-left origin
/// and converting quadratic curves and arcs to cubic Béziers.
class _PdfPathSink implements PathSink {
  _PdfPathSink(this.g, this.h);
  final PdfGraphics g;
  final double h;
  double _x = 0, _y = 0;

  static const _k = 0.5522847498; // cubic approximation of a quarter circle

  @override
  void moveTo(double x, double y) {
    g.moveTo(x, h - y);
    _x = x;
    _y = y;
  }

  @override
  void lineTo(double x, double y) {
    g.lineTo(x, h - y);
    _x = x;
    _y = y;
  }

  @override
  void quadTo(double cx, double cy, double x, double y) {
    final c1x = _x + 2 / 3 * (cx - _x), c1y = _y + 2 / 3 * (cy - _y);
    final c2x = x + 2 / 3 * (cx - x), c2y = y + 2 / 3 * (cy - y);
    g.curveTo(c1x, h - c1y, c2x, h - c2y, x, h - y);
    _x = x;
    _y = y;
  }

  @override
  void quarterArcTo(double cx, double cy, double x, double y) {
    final c1x = _x + _k * (cx - _x), c1y = _y + _k * (cy - _y);
    final c2x = x + _k * (cx - x), c2y = y + _k * (cy - y);
    g.curveTo(c1x, h - c1y, c2x, h - c2y, x, h - y);
    _x = x;
    _y = y;
  }

  @override
  void addCircle(double cx, double cy, double r) => g.drawEllipse(cx, h - cy, r, r);

  @override
  void close() => g.closePath();
}

/// The text box fonts of one document: regular, plus bold and italic faces
/// where available (standard Helvetica faces otherwise).
class _TextFonts {
  _TextFonts(this._doc, Uint8List? regular, this._styled)
    : regular = regular != null ? PdfTtfFont(_doc, ByteData.sublistView(regular)) : PdfFont.helvetica(_doc),
      _ttf = regular != null;

  final PdfDocument _doc;
  final Map<String, Uint8List> _styled;
  final bool _ttf;
  final PdfFont regular;
  final _faces = <String, PdfFont>{};

  PdfFont of({required bool bold, required bool italic}) {
    if (!bold && !italic) return regular;
    final key = '${bold ? 'b' : ''}${italic ? 'i' : ''}';
    return _faces.putIfAbsent(key, () {
      final bytes = _styled[key];
      if (_ttf && bytes != null) return PdfTtfFont(_doc, ByteData.sublistView(bytes));
      // Without the matching TrueType face, a non-Latin-1 regular font is
      // better than a styled face that cannot show the text.
      if (_ttf) return regular;
      return switch (key) {
        'b' => PdfFont.helveticaBold(_doc),
        'i' => PdfFont.helveticaOblique(_doc),
        _ => PdfFont.helveticaBoldOblique(_doc),
      };
    });
  }
}
