import 'package:flutter/foundation.dart';

/// Paper drawn behind ink: plain patterns and structured templates.
///
/// Stored by name in the manifest. A version of Papyr that does not know a
/// name shows the page as blank and keeps the ink.
enum PaperStyle {
  blank,
  ruled,
  grid,
  dotted,

  // Templates.
  engineering,
  isometric,
  cornell,
  todo,
  handwriting,
  music,
  dailyPlanner,
  weeklyPlanner,

  /// A page of the document's source PDF.
  pdf;

  String get label => switch (this) {
    PaperStyle.blank => 'Blank',
    PaperStyle.ruled => 'Ruled',
    PaperStyle.grid => 'Grid',
    PaperStyle.dotted => 'Dotted',
    PaperStyle.engineering => 'Engineering',
    PaperStyle.isometric => 'Isometric',
    PaperStyle.cornell => 'Cornell Notes',
    PaperStyle.todo => 'To-do List',
    PaperStyle.handwriting => 'Handwriting',
    PaperStyle.music => 'Music Staff',
    PaperStyle.dailyPlanner => 'Daily Planner',
    PaperStyle.weeklyPlanner => 'Weekly Planner',
    PaperStyle.pdf => 'PDF page',
  };

  /// Plain patterns.
  static const patterns = [blank, ruled, grid, dotted, engineering, isometric];

  /// Structured layouts.
  static const templates = [cornell, todo, handwriting, music, dailyPlanner, weeklyPlanner];

  /// Every style a user can pick for a page.
  static const paperStyles = [...patterns, ...templates];

  static PaperStyle parse(String? value) =>
      PaperStyle.values.firstWhere((s) => s.name == value, orElse: () => PaperStyle.blank);
}

/// Background of one page.
@immutable
class PageBackground {
  const PageBackground({required this.style, this.spacing = defaultSpacing, this.pdfPageIndex});

  const PageBackground.pdf(int index) : this(style: PaperStyle.pdf, pdfPageIndex: index);

  static const defaultSpacing = 28.0;

  final PaperStyle style;

  /// Line/grid spacing in page points.
  final double spacing;

  /// Zero-based index into the source PDF when [style] is [PaperStyle.pdf].
  final int? pdfPageIndex;

  PageBackground copyWith({PaperStyle? style, double? spacing}) =>
      PageBackground(style: style ?? this.style, spacing: spacing ?? this.spacing, pdfPageIndex: pdfPageIndex);

  Map<String, Object?> toJson() => {
    'type': style.name,
    'spacing': spacing,
    if (pdfPageIndex != null) 'pdfPage': pdfPageIndex,
  };

  factory PageBackground.fromJson(Map<String, Object?> json) => PageBackground(
    style: PaperStyle.parse(json['type'] as String?),
    spacing: (json['spacing'] as num?)?.toDouble() ?? defaultSpacing,
    pdfPageIndex: (json['pdfPage'] as num?)?.toInt(),
  );

  @override
  bool operator ==(Object other) =>
      other is PageBackground && other.style == style && other.spacing == spacing && other.pdfPageIndex == pdfPageIndex;

  @override
  int get hashCode => Object.hash(style, spacing, pdfPageIndex);
}

/// Named page sizes, in points (1/72 inch).
enum PageSizePreset {
  a4('A4', 595.28, 841.89),
  letter('US Letter', 612, 792),
  a5('A5', 419.53, 595.28),
  square('Square', 680, 680),
  widescreen('Widescreen', 960, 540);

  const PageSizePreset(this.label, this.width, this.height);

  final String label;
  final double width;
  final double height;
}

/// A page size to choose from: a built-in preset or one the user saved.
/// Sizes are portrait-agnostic; orientation is chosen separately.
@immutable
class PageSizeOption {
  const PageSizeOption({required this.id, required this.label, required this.width, required this.height});

  PageSizeOption.preset(PageSizePreset p) : this(id: p.name, label: p.label, width: p.width, height: p.height);

  /// A saved size. Its id derives from the name, so saving again under the
  /// same name replaces it.
  PageSizeOption.saved(String name, {required double width, required double height})
    : this(id: '$savedPrefix${name.trim()}', label: name.trim(), width: width, height: height);

  static const savedPrefix = 'saved:';
  static final presets = [for (final p in PageSizePreset.values) PageSizeOption.preset(p)];

  final String id;
  final String label;
  final double width;
  final double height;

  bool get isSaved => id.startsWith(savedPrefix);

  static bool isValidDimension(double v) => v >= minPageDimension && v <= maxPageDimension;

  /// Size in millimetres, for display.
  String get millimetres => '${(width * 25.4 / 72).round()} × ${(height * 25.4 / 72).round()} mm';

  Map<String, Object?> toJson() => {'name': label, 'width': width, 'height': height};

  /// Null when [json] is malformed or out of range.
  static PageSizeOption? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'], w = json['width'], h = json['height'];
    if (name is! String || name.trim().isEmpty || w is! num || h is! num) return null;
    if (!isValidDimension(w.toDouble()) || !isValidDimension(h.toDouble())) return null;
    return PageSizeOption.saved(name, width: w.toDouble(), height: h.toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is PageSizeOption && other.id == id && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(id, width, height);
}

/// Allowed range for custom page dimensions, in points.
const double minPageDimension = 144; // 2 in
const double maxPageDimension = 2880; // 40 in

/// One page of a document: identity, size and background. Ink lives in a
/// separate file so pages can be loaded lazily.
@immutable
class PageSpec {
  const PageSpec({
    required this.id,
    required this.width,
    required this.height,
    required this.background,
    this.bookmark,
  });

  final String id;
  final double width;
  final double height;
  final PageBackground background;

  /// Bookmark name, or null when the page is not bookmarked.
  final String? bookmark;

  bool get isPdf => background.style == PaperStyle.pdf;

  PageSpec copyWith({String? id, double? width, double? height, PageBackground? background}) => PageSpec(
    id: id ?? this.id,
    width: width ?? this.width,
    height: height ?? this.height,
    background: background ?? this.background,
    bookmark: bookmark,
  );

  /// A copy with [name] as its bookmark (null removes it).
  PageSpec withBookmark(String? name) =>
      PageSpec(id: id, width: width, height: height, background: background, bookmark: name);

  Map<String, Object?> toJson() => {
    'id': id,
    'width': width,
    'height': height,
    'background': background.toJson(),
    if (bookmark != null) 'bookmark': bookmark,
  };

  factory PageSpec.fromJson(Map<String, Object?> json) => PageSpec(
    id: json['id']! as String,
    width: (json['width']! as num).toDouble(),
    height: (json['height']! as num).toDouble(),
    background: PageBackground.fromJson((json['background'] as Map?)?.cast<String, Object?>() ?? const {}),
    bookmark: json['bookmark'] as String?,
  );
}
