import 'package:flutter/foundation.dart';

import '../geometry/shape_builder.dart';
import '../model/stroke.dart';

/// The edge of the editor the toolbar sits on.
enum ToolbarDock {
  bottom('Bottom'),
  left('Left'),
  right('Right'),
  top('Top');

  const ToolbarDock(this.label);
  final String label;

  bool get isVertical => this == left || this == right;
}

/// The corner the toolbar shrinks into.
enum ToolbarCorner {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight;

  bool get isLeft => this == topLeft || this == bottomLeft;
  bool get isTop => this == topLeft || this == topRight;
}

enum ToolKind {
  pen('Pen', 'P'),
  pencil('Pencil', 'B'),
  highlighter('Highlighter', 'H'),
  eraser('Eraser', 'E'),
  select('Select', 'S'),
  lasso('Lasso', 'L'),
  shape('Shape', 'R'),
  text('Text', 'T'),
  laser('Laser Pointer', 'K');

  const ToolKind(this.label, this.shortcut);
  final String label;

  /// Single-key shortcut when the canvas has focus.
  final String shortcut;

  StrokeTool? get strokeTool => switch (this) {
    ToolKind.pen => StrokeTool.pen,
    ToolKind.pencil => StrokeTool.pencil,
    ToolKind.highlighter => StrokeTool.highlighter,
    _ => null,
  };

  bool get selects => this == ToolKind.select || this == ToolKind.lasso;

  /// Tools that make marks with a pen or finger (as opposed to selecting).
  bool get marks => strokeTool != null || this == ToolKind.shape || this == ToolKind.laser;
}

enum EraserMode {
  /// Removes whole strokes that are touched.
  stroke('Whole stroke'),

  /// Removes only the ink under the eraser.
  precise('Precise');

  const EraserMode(this.label);
  final String label;
}

/// Colour, width and opacity of one ink tool.
@immutable
class InkToolConfig {
  const InkToolConfig({required this.color, required this.width, this.opacity});
  final int color;
  final double width;

  /// Null for the tool's usual opacity.
  final double? opacity;

  /// The colour strokes are stored with: [color] carrying [opacity].
  int get ink => InkOpacity.withOpacity(color, opacity);

  InkToolConfig copyWith({int? color, double? width, double? opacity}) =>
      InkToolConfig(color: color ?? this.color, width: width ?? this.width, opacity: opacity ?? this.opacity);
}

/// A saved pen: tool, colour, width and opacity, picked with one click (or 1–9).
@immutable
class PenPreset {
  const PenPreset({required this.tool, required this.color, required this.width, this.opacity});

  final StrokeTool tool;
  final int color;
  final double width;

  /// Null for the tool's usual opacity.
  final double? opacity;

  ToolKind get toolKind => switch (tool) {
    StrokeTool.pen => ToolKind.pen,
    StrokeTool.pencil => ToolKind.pencil,
    StrokeTool.highlighter => ToolKind.highlighter,
  };

  Map<String, Object?> toJson() => {'tool': tool.name, 'color': color, 'width': width, 'opacity': ?opacity};

  static PenPreset? fromJson(Object? json) {
    if (json is! Map) return null;
    final tool = StrokeTool.values.where((t) => t.name == json['tool']).firstOrNull;
    final color = json['color'], width = json['width'];
    if (tool == null || color is! int || width is! num) return null;
    return PenPreset(
      tool: tool,
      color: color,
      width: width.toDouble().clamp(0.5, 40),
      opacity: ToolSettings._opacity(json['opacity']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PenPreset &&
      other.tool == tool &&
      other.color == color &&
      other.width == width &&
      other.opacity == opacity;

  @override
  int get hashCode => Object.hash(tool, color, width, opacity);
}

/// Current tool and per-tool configuration. Independent of any document.
class ToolSettings extends ChangeNotifier {
  ToolKind _tool = ToolKind.pen;
  final Map<StrokeTool, InkToolConfig> _ink = {
    StrokeTool.pen: const InkToolConfig(color: 0xFF1F2430, width: 2.2),
    StrokeTool.pencil: const InkToolConfig(color: 0xFF4A4F5C, width: 1.6),
    StrokeTool.highlighter: const InkToolConfig(color: 0xFFFFD43B, width: 14),
  };
  EraserMode _eraserMode = EraserMode.precise;
  double _eraserRadius = 10; // screen pixels
  ShapeKind _shape = ShapeKind.rectangle;
  ToolbarDock _toolbarDock = ToolbarDock.bottom;
  ToolbarCorner? _toolbarCorner;
  bool _hideToolbarWhileWriting = true;
  int _laserColor = laserPalette.first;

  /// The edge the toolbar sits on (when it is not shrunk).
  ToolbarDock get toolbarDock => _toolbarDock;

  /// The corner the toolbar is shrunk into, or null while it is open.
  ToolbarCorner? get toolbarCorner => _toolbarCorner;

  /// Opens the toolbar on [dock], or where it was last.
  void openToolbar([ToolbarDock? dock]) {
    _toolbarDock = dock ?? _toolbarDock;
    _toolbarCorner = null;
    notifyListeners();
  }

  /// Shrinks the toolbar into [corner], or the one nearest its edge.
  void shrinkToolbar([ToolbarCorner? corner]) {
    _toolbarCorner =
        corner ??
        switch (_toolbarDock) {
          ToolbarDock.left => ToolbarCorner.bottomLeft,
          ToolbarDock.top => ToolbarCorner.topRight,
          _ => ToolbarCorner.bottomRight,
        };
    notifyListeners();
  }

  /// Whether the toolbar fades away while the pen is down.
  bool get hideToolbarWhileWriting => _hideToolbarWhileWriting;
  set hideToolbarWhileWriting(bool value) {
    _hideToolbarWhileWriting = value;
    notifyListeners();
  }

  /// Laser pointer colours: bright, readable on paper and on dark PDFs.
  static const laserPalette = <int>[
    0xFFFF3B30, // red
    0xFF30D158, // green
    0xFF0A84FF, // blue
    0xFFFF2D92, // pink
  ];

  double _textFontSize = 16;
  int _textColor = 0xFF1F2430;

  /// Style for new text boxes.
  double get textFontSize => _textFontSize;
  set textFontSize(double value) {
    if (value == _textFontSize) return;
    _textFontSize = value;
    notifyListeners();
  }

  int get textColor => _textColor;
  set textColor(int value) {
    if (value == _textColor) return;
    _textColor = value;
    notifyListeners();
  }

  int get laserColor => _laserColor;
  set laserColor(int value) {
    if (value == _laserColor) return;
    _laserColor = value;
    notifyListeners();
  }

  /// Pen colours offered in the toolbar.
  static const inkPalette = <int>[
    0xFF1F2430, // ink black
    0xFF3B5BDB, // indigo
    0xFF1971C2, // blue
    0xFF2B8A3E, // green
    0xFFE03131, // red
    0xFFE8590C, // orange
    0xFF862E9C, // violet
    0xFF868E96, // grey
  ];

  static const highlighterPalette = <int>[
    0xFFFFD43B, // yellow
    0xFF8CE99A, // green
    0xFF74C0FC, // blue
    0xFFFFA8A8, // pink
    0xFFFFC078, // orange
    0xFFD0BFFF, // lavender
    0xFF66D9E8, // cyan
  ];

  static const widthPresets = {
    StrokeTool.pen: [1.2, 2.2, 3.6, 6.0],
    StrokeTool.pencil: [0.9, 1.6, 2.6, 4.0],
    StrokeTool.highlighter: [8.0, 14.0, 20.0, 28.0],
  };

  static const eraserSizes = [6.0, 10.0, 18.0, 30.0];

  ToolKind get tool => _tool;
  EraserMode get eraserMode => _eraserMode;
  double get eraserRadius => _eraserRadius;
  ShapeKind get shape => _shape;

  InkToolConfig config(StrokeTool tool) => _ink[tool]!;

  /// The ink tool whose colour/width the toolbar currently edits.
  StrokeTool get activeInkTool => _tool.strokeTool ?? StrokeTool.pen;

  set tool(ToolKind value) {
    if (value == _tool) return;
    _previousTool = _tool;
    _tool = value;
    notifyListeners();
  }

  ToolKind? _previousTool;

  /// The tool used before the current one (for Apple Pencil double-tap).
  ToolKind? get previousTool => _previousTool;

  /// Apple Pencil double-tap, as the user set it up in iPad Settings:
  /// `switchEraser` toggles the eraser, `switchPrevious` goes back to the
  /// last tool; other choices are left to the system.
  void pencilTap(String action) {
    switch (action) {
      case 'switchEraser':
        tool = _tool == ToolKind.eraser ? (_previousTool ?? ToolKind.pen) : ToolKind.eraser;
      case 'switchPrevious':
        if (_previousTool case final previous?) tool = previous;
    }
  }

  set eraserMode(EraserMode value) {
    _eraserMode = value;
    notifyListeners();
  }

  set eraserRadius(double value) {
    _eraserRadius = value;
    notifyListeners();
  }

  set shape(ShapeKind value) {
    _shape = value;
    notifyListeners();
  }

  // ------------------------------------------------- custom colours, pens

  static const maxCustomColors = 12;
  static const maxPresets = 9;

  List<int> _customColors = const [];
  List<PenPreset> _presets = const [];

  /// Colours the user mixed, newest first.
  List<int> get customColors => _customColors;

  /// Saved pens, in the order they were saved (1–9 picks them).
  List<PenPreset> get presets => _presets;

  /// Adds [color] to the custom colours (or moves it to the front).
  void addCustomColor(int color) {
    final c = color | 0xFF000000;
    _customColors = List.unmodifiable([c, ..._customColors.where((x) => x != c)].take(maxCustomColors));
    notifyListeners();
  }

  void removeCustomColor(int color) {
    _customColors = List.unmodifiable(_customColors.where((x) => x != color));
    notifyListeners();
  }

  /// The pen in use now, as a preset.
  PenPreset get currentPen {
    final tool = activeInkTool;
    final c = config(tool);
    return PenPreset(tool: tool, color: c.color, width: c.width, opacity: c.opacity);
  }

  /// Saves the current pen. False when it is already saved or the list is full.
  bool saveCurrentPen() {
    final pen = currentPen;
    if (_presets.contains(pen) || _presets.length >= maxPresets) return false;
    _presets = List.unmodifiable([..._presets, pen]);
    notifyListeners();
    return true;
  }

  void removePreset(PenPreset preset) {
    _presets = List.unmodifiable(_presets.where((p) => p != preset));
    notifyListeners();
  }

  /// Switches to [preset]'s tool, colour and width.
  void applyPreset(PenPreset preset) {
    _tool = preset.toolKind;
    _ink[preset.tool] = InkToolConfig(color: preset.color, width: preset.width, opacity: preset.opacity);
    notifyListeners();
  }

  /// Whether [preset] is the pen in use.
  bool isCurrent(PenPreset preset) => _tool == preset.toolKind && currentPen == preset;

  // ----------------------------------------------------------- persistence

  Map<String, Object?> toJson() => {
    'schema': 1,
    'ink': {
      for (final MapEntry(key: tool, value: c) in _ink.entries)
        tool.name: {'color': c.color, 'width': c.width, 'opacity': ?c.opacity},
    },
    'eraserMode': _eraserMode.name,
    'eraserRadius': _eraserRadius,
    'shape': _shape.name,
    'textFontSize': _textFontSize,
    'textColor': _textColor,
    'laserColor': _laserColor,
    'customColors': _customColors,
    'presets': [for (final p in _presets) p.toJson()],
    'toolbar': {
      'dock': _toolbarDock.name,
      'corner': ?_toolbarCorner?.name,
      'hideWhileWriting': _hideToolbarWhileWriting,
    },
  };

  /// Takes back what [toJson] wrote; unknown or broken values keep defaults.
  void restore(Map<String, Object?> json) {
    final ink = json['ink'];
    if (ink is Map) {
      for (final tool in StrokeTool.values) {
        final c = ink[tool.name];
        if (c is Map && c['color'] is int && c['width'] is num) {
          _ink[tool] = InkToolConfig(
            color: c['color'] as int,
            width: (c['width'] as num).toDouble().clamp(0.5, 40),
            opacity: _opacity(c['opacity']),
          );
        }
      }
    }
    T? named<T extends Enum>(List<T> values, Object? name) => values.where((v) => v.name == name).firstOrNull;
    _eraserMode = named(EraserMode.values, json['eraserMode']) ?? _eraserMode;
    _shape = named(ShapeKind.values, json['shape']) ?? _shape;
    if (json['eraserRadius'] case final num r) _eraserRadius = r.toDouble().clamp(2, 60);
    if (json['textFontSize'] case final num f) _textFontSize = f.toDouble().clamp(4, 400);
    if (json['textColor'] case final int c) _textColor = c;
    if (json['laserColor'] case final int c) _laserColor = c;
    if (json['customColors'] case final List<Object?> list) {
      _customColors = List.unmodifiable(list.whereType<int>().take(maxCustomColors));
    }
    if (json['toolbar'] case final Map<Object?, Object?> bar) {
      _toolbarDock = named(ToolbarDock.values, bar['dock']) ?? _toolbarDock;
      _toolbarCorner = named(ToolbarCorner.values, bar['corner']);
      if (bar['hideWhileWriting'] case final bool hide) _hideToolbarWhileWriting = hide;
    }
    if (json['presets'] case final List<Object?> list) {
      _presets = List.unmodifiable(list.map(PenPreset.fromJson).nonNulls.take(maxPresets));
    }
    notifyListeners();
  }

  void setColor(StrokeTool tool, int color) {
    _ink[tool] = _ink[tool]!.copyWith(color: color);
    notifyListeners();
  }

  static double? _opacity(Object? value) => value is num ? value.toDouble().clamp(0.05, 1.0) : null;

  /// How opaque [tool]'s ink is, chosen or usual.
  double opacityOf(StrokeTool tool) => _ink[tool]!.opacity ?? InkOpacity.normal(tool);

  void setOpacity(StrokeTool tool, double opacity) {
    _ink[tool] = _ink[tool]!.copyWith(opacity: _opacity(opacity));
    notifyListeners();
  }

  void setWidth(StrokeTool tool, double width) {
    _ink[tool] = _ink[tool]!.copyWith(width: width.clamp(0.5, 40));
    notifyListeners();
  }
}
