import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

/// How a stretch of text in a text box is styled, beyond the box's own
/// size and colour.
@immutable
class TextMarks {
  const TextMarks({this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.color});

  static const plain = TextMarks();

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;

  /// Overrides the box colour; null uses it.
  final int? color;

  bool get isPlain => !bold && !italic && !underline && !strike && color == null;

  TextMarks copyWith({bool? bold, bool? italic, bool? underline, bool? strike, int? Function()? color}) => TextMarks(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    color: color == null ? this.color : color(),
  );

  bool has(TextMark mark) => switch (mark) {
    TextMark.bold => bold,
    TextMark.italic => italic,
    TextMark.underline => underline,
    TextMark.strike => strike,
  };

  TextMarks withMark(TextMark mark, bool on) => switch (mark) {
    TextMark.bold => copyWith(bold: on),
    TextMark.italic => copyWith(italic: on),
    TextMark.underline => copyWith(underline: on),
    TextMark.strike => copyWith(strike: on),
  };

  TextStyle apply(TextStyle base) {
    final lines = [if (underline) TextDecoration.underline, if (strike) TextDecoration.lineThrough];
    return base.copyWith(
      fontWeight: bold ? FontWeight.w700 : null,
      fontStyle: italic ? FontStyle.italic : null,
      color: color == null ? null : Color(color!),
      decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
      decorationColor: color == null ? null : Color(color!),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TextMarks &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.color == color;

  @override
  int get hashCode => Object.hash(bold, italic, underline, strike, color);
}

enum TextMark { bold, italic, underline, strike }

/// [marks] applied to the characters from [start] (inclusive) to [end].
@immutable
class TextRun {
  const TextRun(this.start, this.end, this.marks);
  final int start;
  final int end;
  final TextMarks marks;

  Map<String, Object?> toJson() => {
    's': start,
    'e': end,
    if (marks.bold) 'b': 1,
    if (marks.italic) 'i': 1,
    if (marks.underline) 'u': 1,
    if (marks.strike) 'x': 1,
    if (marks.color != null) 'c': marks.color,
  };

  static TextRun? fromJson(Object? json) {
    if (json is! Map) return null;
    final s = json['s'], e = json['e'];
    if (s is! int || e is! int || e <= s || s < 0) return null;
    return TextRun(
      s,
      e,
      TextMarks(
        bold: json['b'] == 1,
        italic: json['i'] == 1,
        underline: json['u'] == 1,
        strike: json['x'] == 1,
        color: json['c'] as int?,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TextRun && other.start == start && other.end == end && other.marks == marks;

  @override
  int get hashCode => Object.hash(start, end, marks);

  @override
  String toString() => 'TextRun($start, $end, b:${marks.bold} i:${marks.italic})';
}

/// Operations on style runs. Runs are sorted, never overlap, never empty,
/// and only describe styled text (plain text has no run).
abstract final class RichRuns {
  /// The marks of each character, for [length] characters.
  static List<TextMarks> _perChar(List<TextRun> runs, int length) {
    final out = List<TextMarks>.filled(length, TextMarks.plain);
    for (final r in runs) {
      for (var i = r.start; i < r.end && i < length; i++) {
        out[i] = r.marks;
      }
    }
    return out;
  }

  static List<TextRun> _fromPerChar(List<TextMarks> marks) {
    final out = <TextRun>[];
    var i = 0;
    while (i < marks.length) {
      var j = i + 1;
      while (j < marks.length && marks[j] == marks[i]) {
        j++;
      }
      if (!marks[i].isPlain) out.add(TextRun(i, j, marks[i]));
      i = j;
    }
    return out;
  }

  /// Keeps only runs that fit [length], merged and sorted.
  static List<TextRun> normalize(List<TextRun> runs, int length) => _fromPerChar(_perChar(runs, length));

  /// The marks new text typed at [offset] gets: those of the character
  /// before it (or after it, at the very start).
  static TextMarks marksAt(List<TextRun> runs, int offset) {
    final at = offset > 0 ? offset - 1 : 0;
    for (final r in runs) {
      if (r.start <= at && at < r.end) return r.marks;
    }
    return TextMarks.plain;
  }

  /// Moves the runs along with an edit from [oldText] to [newText]. Typed
  /// text gets [typing], or else the marks of the text before it.
  static List<TextRun> adjust(List<TextRun> runs, String oldText, String newText, {TextMarks? typing}) {
    if (oldText == newText) return runs;
    var prefix = 0;
    final maxPrefix = oldText.length < newText.length ? oldText.length : newText.length;
    while (prefix < maxPrefix && oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < oldText.length - prefix &&
        suffix < newText.length - prefix &&
        oldText.codeUnitAt(oldText.length - 1 - suffix) == newText.codeUnitAt(newText.length - 1 - suffix)) {
      suffix++;
    }
    final old = _perChar(runs, oldText.length);
    final inserted = newText.length - prefix - suffix;
    final style = typing ?? marksAt(runs, prefix);
    final next = [
      ...old.sublist(0, prefix),
      for (var i = 0; i < inserted; i++) style,
      ...old.sublist(oldText.length - suffix),
    ];
    return _fromPerChar(next);
  }

  /// Changes the marks of [start]..[end] with [change].
  static List<TextRun> apply(List<TextRun> runs, int length, int start, int end, TextMarks Function(TextMarks) change) {
    final marks = _perChar(runs, length);
    for (var i = start.clamp(0, length); i < end.clamp(0, length); i++) {
      marks[i] = change(marks[i]);
    }
    return _fromPerChar(marks);
  }

  /// Whether every character of [start]..[end] has [mark].
  static bool all(List<TextRun> runs, int length, int start, int end, TextMark mark) {
    if (end <= start) return false;
    final marks = _perChar(runs, length);
    for (var i = start.clamp(0, length); i < end.clamp(0, length); i++) {
      if (!marks[i].has(mark)) return false;
    }
    return true;
  }

  /// [text] as styled spans on top of [base].
  static TextSpan span(String text, List<TextRun> runs, TextStyle base) {
    if (runs.isEmpty) return TextSpan(text: text, style: base);
    final children = <TextSpan>[];
    var at = 0;
    for (final r in runs) {
      if (r.start >= text.length) break;
      if (r.start > at) children.add(TextSpan(text: text.substring(at, r.start)));
      final end = r.end.clamp(r.start, text.length);
      children.add(TextSpan(text: text.substring(r.start, end), style: r.marks.apply(base)));
      at = end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: base, children: children);
  }
}

/// Bulleted and numbered lists in plain text: "• " and "1. " at the start
/// of a line.
abstract final class TextLists {
  static final _bullet = RegExp(r'^• ');
  static final _number = RegExp(r'^(\d+)\. ');

  /// What starts a list line, or null.
  static String? markerOf(String line) => _bullet.firstMatch(line)?.group(0) ?? _number.firstMatch(line)?.group(0);

  /// Lines touched by [start]..[end], as (start offset, line text).
  static List<(int, String)> _lines(String text, int start, int end) {
    final out = <(int, String)>[];
    var lineStart = text.lastIndexOf('\n', start > 0 ? start - 1 : 0) + 1;
    if (start == 0) lineStart = 0;
    while (true) {
      var lineEnd = text.indexOf('\n', lineStart);
      if (lineEnd < 0) lineEnd = text.length;
      out.add((lineStart, text.substring(lineStart, lineEnd)));
      if (lineEnd >= end || lineEnd >= text.length) break;
      lineStart = lineEnd + 1;
    }
    return out;
  }

  /// Turns the lines of the selection into a list (bulleted, or numbered
  /// from 1), or back into plain lines when they already are that kind.
  /// Returns the new text, runs and selection.
  static (String, List<TextRun>, int, int) toggle(
    String text,
    List<TextRun> runs,
    int start,
    int end, {
    required bool numbered,
  }) {
    final lines = _lines(text, start, end);
    bool isKind(String l) => numbered ? _number.hasMatch(l) : _bullet.hasMatch(l);
    final remove = lines.every((l) => isKind(l.$2));
    var out = text;
    var outRuns = runs;
    var selStart = start, selEnd = end;
    // From the last line up, so earlier offsets stay valid.
    for (var i = lines.length - 1; i >= 0; i--) {
      final (at, line) = lines[i];
      final existing = markerOf(line);
      final replacement = remove ? '' : (numbered ? '${i + 1}. ' : '• ');
      final cut = existing?.length ?? 0;
      final next = out.replaceRange(at, at + cut, replacement);
      outRuns = RichRuns.adjust(outRuns, out, next, typing: TextMarks.plain);
      final delta = replacement.length - cut;
      if (selStart > at) selStart = (selStart + delta).clamp(at, next.length);
      if (selEnd >= at) selEnd = (selEnd + delta).clamp(at, next.length);
      out = next;
    }
    return (out, outRuns, selStart, selEnd);
  }

  /// After Return was pressed at [caret] (the new line already inserted):
  /// continues the list on the new line, or ends it when the line left
  /// behind was an empty list item. Null when nothing changes.
  static (String, int)? continueAfterReturn(String text, int caret) {
    if (caret <= 0 || caret > text.length || text[caret - 1] != '\n') return null;
    final prevStart = text.lastIndexOf('\n', caret - 2) + 1;
    final prev = text.substring(prevStart, caret - 1);
    final marker = markerOf(prev);
    if (marker == null) return null;
    if (prev.length == marker.length) {
      // An empty item: Return ends the list.
      return (text.replaceRange(prevStart, caret, ''), prevStart);
    }
    final number = _number.firstMatch(marker);
    final nextMarker = number == null ? marker : '${int.parse(number.group(1)!) + 1}. ';
    return (text.replaceRange(caret, caret, nextMarker), caret + nextMarker.length);
  }
}
