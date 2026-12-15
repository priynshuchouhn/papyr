import 'dart:math' as math;
import 'dart:ui';

import '../../../core/models/page_spec.dart';

/// How a paper line is drawn. Colours live in the renderers.
enum PaperInk {
  /// Regular ruling.
  line,

  /// Minor grid lines and guides.
  faint,

  /// Section dividers, boxes and staves.
  strong,

  /// The red margin of ruled paper.
  margin,
}

/// A straight line in page points.
class PaperLine {
  const PaperLine(this.a, this.b, [this.ink = PaperInk.line]);
  final Offset a;
  final Offset b;
  final PaperInk ink;

  @override
  String toString() => 'PaperLine($a, $b, ${ink.name})';
}

/// A small printed caption, such as a weekday on a planner. [at] is the
/// top-left corner of the text, [size] the font size in points.
class PaperLabel {
  const PaperLabel(this.at, this.text, {this.size = 8});
  final Offset at;
  final String text;
  final double size;
}

/// Pure description of a paper pattern, shared by on-screen painting,
/// thumbnails and vector PDF export so all of them always match.
class PaperGeometry {
  const PaperGeometry({this.lines = const [], this.dots = const [], this.labels = const []});

  final List<PaperLine> lines;
  final List<Offset> dots;
  final List<PaperLabel> labels;

  bool get isEmpty => lines.isEmpty && dots.isEmpty && labels.isEmpty;

  static PaperGeometry of(Size size, PageBackground bg) {
    final s = bg.spacing.clamp(8.0, 200.0);
    final w = size.width, h = size.height;
    // Outer margin for templates: about 6 % of the short side.
    final m = (math.min(w, h) * 0.06).clamp(20.0, 48.0);
    return switch (bg.style) {
      PaperStyle.blank || PaperStyle.pdf => const PaperGeometry(),
      PaperStyle.ruled => PaperGeometry(
        lines: [
          for (var y = s * 3; y < h - s * 0.5; y += s) PaperLine(Offset(0, y), Offset(w, y)),
          PaperLine(Offset(s * 2.6, 0), Offset(s * 2.6, h), PaperInk.margin),
        ],
      ),
      PaperStyle.grid => PaperGeometry(
        lines: [
          for (var y = s; y < h; y += s) PaperLine(Offset(0, y), Offset(w, y)),
          for (var x = s; x < w; x += s) PaperLine(Offset(x, 0), Offset(x, h)),
        ],
      ),
      PaperStyle.dotted => PaperGeometry(
        dots: [
          for (var y = s; y < h; y += s)
            for (var x = s; x < w; x += s) Offset(x, y),
        ],
      ),
      PaperStyle.engineering => _engineering(w, h, s),
      PaperStyle.isometric => _isometric(w, h, s),
      PaperStyle.cornell => _cornell(w, h, s),
      PaperStyle.todo => _todo(w, h, s, m),
      PaperStyle.handwriting => _handwriting(w, h, s, m),
      PaperStyle.music => _music(w, h, m),
      PaperStyle.dailyPlanner => _daily(w, h, s, m),
      PaperStyle.weeklyPlanner => _weekly(w, h, s, m),
    };
  }

  /// Fine grid with a heavier line every fifth cell.
  static PaperGeometry _engineering(double w, double h, double s) {
    final c = (s / 2).clamp(5.0, 40.0);
    return PaperGeometry(
      lines: [
        for (var i = 1; i * c < h; i++)
          PaperLine(Offset(0, i * c), Offset(w, i * c), i % 5 == 0 ? PaperInk.line : PaperInk.faint),
        for (var i = 1; i * c < w; i++)
          PaperLine(Offset(i * c, 0), Offset(i * c, h), i % 5 == 0 ? PaperInk.line : PaperInk.faint),
      ],
    );
  }

  /// Triangular dot grid for isometric drawing.
  static PaperGeometry _isometric(double w, double h, double s) {
    final dy = s * math.sqrt(3) / 2;
    return PaperGeometry(
      dots: [
        for (var row = 0; s / 2 + row * dy < h; row++)
          for (var x = row.isOdd ? s : s / 2; x < w; x += s) Offset(x, s / 2 + row * dy),
      ],
    );
  }

  /// Cornell notes: cue column, note area and a summary box at the bottom.
  static PaperGeometry _cornell(double w, double h, double s) {
    final top = s * 3;
    final summaryTop = h - math.max(h * 0.2, s * 5);
    final cueX = w * 0.3;
    return PaperGeometry(
      lines: [
        PaperLine(Offset(0, top), Offset(w, top), PaperInk.strong),
        PaperLine(Offset(cueX, top), Offset(cueX, summaryTop), PaperInk.strong),
        PaperLine(Offset(0, summaryTop), Offset(w, summaryTop), PaperInk.strong),
        for (var y = top + s; y < summaryTop - s * 0.4; y += s) PaperLine(Offset(0, y), Offset(w, y)),
        for (var y = summaryTop + s; y < h - s * 0.5; y += s) PaperLine(Offset(0, y), Offset(w, y), PaperInk.faint),
      ],
      labels: [
        PaperLabel(Offset(s * 0.5, top + 4), 'Cues'),
        PaperLabel(Offset(cueX + s * 0.5, top + 4), 'Notes'),
        PaperLabel(Offset(s * 0.5, summaryTop + 4), 'Summary'),
      ],
    );
  }

  /// Checklist: a box at the start of every line.
  static PaperGeometry _todo(double w, double h, double s, double m) {
    final row = math.max(s, 22.0);
    final box = row * 0.48;
    final top = m + 28;
    final lines = <PaperLine>[PaperLine(Offset(m, top), Offset(w - m, top), PaperInk.strong)];
    for (var y = top + row; y <= h - m; y += row) {
      lines.add(PaperLine(Offset(m, y), Offset(w - m, y)));
      final r = Rect.fromLTWH(m + 2, y - row / 2 - box / 2, box, box);
      lines.addAll(_rect(r, PaperInk.strong));
    }
    return PaperGeometry(lines: lines, labels: [PaperLabel(Offset(m, m + 8), 'To do', size: 11)]);
  }

  /// Handwriting practice: top line, dashed midline and baseline.
  static PaperGeometry _handwriting(double w, double h, double s, double m) {
    final band = math.max(s * 1.4, 24.0);
    final gap = band * 0.6;
    final lines = <PaperLine>[];
    for (var y = m; y + band <= h - m; y += band + gap) {
      lines
        ..add(PaperLine(Offset(m, y), Offset(w - m, y), PaperInk.faint))
        ..addAll(_dashed(Offset(m, y + band / 2), w - 2 * m, 4, 3))
        ..add(PaperLine(Offset(m, y + band), Offset(w - m, y + band), PaperInk.strong));
    }
    return PaperGeometry(lines: lines);
  }

  /// Music staves: five lines, joined by a bar line at each end.
  static PaperGeometry _music(double w, double h, double m) {
    final g = (w / 85).clamp(5.0, 10.0); // gap between staff lines
    final staff = g * 4;
    final pitch = staff + g * 6;
    final lines = <PaperLine>[];
    for (var top = m + 12; top + staff <= h - m; top += pitch) {
      for (var i = 0; i < 5; i++) {
        lines.add(PaperLine(Offset(m, top + i * g), Offset(w - m, top + i * g), PaperInk.strong));
      }
      lines
        ..add(PaperLine(Offset(m, top), Offset(m, top + staff), PaperInk.strong))
        ..add(PaperLine(Offset(w - m, top), Offset(w - m, top + staff), PaperInk.strong));
    }
    return PaperGeometry(lines: lines);
  }

  /// Daily planner: date line, hours from 7:00 to 21:00 with half-hour
  /// guides and, on wide enough pages, a ruled notes column.
  static PaperGeometry _daily(double w, double h, double s, double m) {
    const first = 7, last = 21;
    final top = m + 30;
    final bottom = h - m;
    final hasNotes = w >= 480;
    final scheduleRight = hasNotes ? w * 0.62 : w - m;
    final rowH = (bottom - top) / (last - first + 1);
    final timeX = m + 34;
    final lines = <PaperLine>[
      PaperLine(Offset(m, top), Offset(w - m, top), PaperInk.strong),
      PaperLine(Offset(timeX, top), Offset(timeX, bottom), PaperInk.faint),
    ];
    final labels = <PaperLabel>[PaperLabel(Offset(m, m + 6), 'Date', size: 9)];
    for (var hour = first; hour <= last; hour++) {
      final y = top + (hour - first) * rowH;
      if (hour > first) lines.add(PaperLine(Offset(m, y), Offset(scheduleRight, y)));
      lines.add(PaperLine(Offset(timeX, y + rowH / 2), Offset(scheduleRight, y + rowH / 2), PaperInk.faint));
      labels.add(PaperLabel(Offset(m, y + 3), '$hour:00', size: 7));
    }
    lines.add(PaperLine(Offset(m, bottom), Offset(scheduleRight, bottom)));
    if (hasNotes) {
      final x = scheduleRight + 16;
      lines.add(PaperLine(Offset(scheduleRight, top), Offset(scheduleRight, bottom), PaperInk.strong));
      labels.add(PaperLabel(Offset(x, top + 5), 'Notes', size: 8));
      for (var y = top + 22 + s; y <= bottom; y += s) {
        lines.add(PaperLine(Offset(x, y), Offset(w - m, y)));
      }
    }
    return PaperGeometry(lines: lines, labels: labels);
  }

  /// Weekly planner: a box per day plus one for notes, 2 × 4 on portrait
  /// pages and 4 × 2 on landscape ones.
  static PaperGeometry _weekly(double w, double h, double s, double m) {
    const names = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday', 'Notes'];
    final landscape = w > h;
    final cols = landscape ? 4 : 2, rows = landscape ? 2 : 4;
    final top = m + 28;
    final area = Rect.fromLTRB(m, top, w - m, h - m);
    final cw = area.width / cols, ch = area.height / rows;
    final lines = <PaperLine>[..._rect(area, PaperInk.strong)];
    for (var c = 1; c < cols; c++) {
      lines.add(
        PaperLine(Offset(area.left + c * cw, area.top), Offset(area.left + c * cw, area.bottom), PaperInk.strong),
      );
    }
    for (var r = 1; r < rows; r++) {
      lines.add(
        PaperLine(Offset(area.left, area.top + r * ch), Offset(area.right, area.top + r * ch), PaperInk.strong),
      );
    }
    final labels = <PaperLabel>[PaperLabel(Offset(m, m + 6), 'Week of', size: 9)];
    final rule = math.max(s * 0.8, 16.0);
    for (var i = 0; i < names.length; i++) {
      // Days run down the columns on portrait pages, across rows on landscape.
      final col = landscape ? i % cols : i ~/ rows;
      final row = landscape ? i ~/ cols : i % rows;
      final cell = Rect.fromLTWH(area.left + col * cw, area.top + row * ch, cw, ch);
      labels.add(PaperLabel(cell.topLeft + const Offset(7, 6), names[i], size: 8));
      for (var y = cell.top + 22 + rule; y < cell.bottom - 4; y += rule) {
        lines.add(PaperLine(Offset(cell.left + 7, y), Offset(cell.right - 7, y), PaperInk.faint));
      }
    }
    return PaperGeometry(lines: lines, labels: labels);
  }

  static List<PaperLine> _rect(Rect r, PaperInk ink) => [
    PaperLine(r.topLeft, r.topRight, ink),
    PaperLine(r.topRight, r.bottomRight, ink),
    PaperLine(r.bottomRight, r.bottomLeft, ink),
    PaperLine(r.bottomLeft, r.topLeft, ink),
  ];

  static List<PaperLine> _dashed(Offset start, double length, double dash, double gap) => [
    for (var x = 0.0; x < length; x += dash + gap)
      PaperLine(start + Offset(x, 0), start + Offset(math.min(x + dash, length), 0)),
  ];
}
