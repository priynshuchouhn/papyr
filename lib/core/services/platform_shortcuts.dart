import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Builds keyboard shortcuts with the platform's primary modifier:
/// ⌘ on macOS, Ctrl on Windows and Linux.
class PlatformShortcuts {
  const PlatformShortcuts({required this.isApple});

  factory PlatformShortcuts.current() => PlatformShortcuts(isApple: Platform.isMacOS || Platform.isIOS);

  final bool isApple;

  SingleActivator primary(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
      SingleActivator(key, meta: isApple, control: !isApple, shift: shift, alt: alt);

  /// Redo: ⌘⇧Z on macOS; Ctrl+Y (and Ctrl+Shift+Z) on Windows.
  List<SingleActivator> get redo => [
    primary(LogicalKeyboardKey.keyZ, shift: true),
    if (!isApple) primary(LogicalKeyboardKey.keyY),
  ];

  /// Label for menus and tooltips, e.g. "⌘N" or "Ctrl+N".
  String label(String key, {bool shift = false, bool alt = false}) =>
      isApple ? '${alt ? '⌥' : ''}${shift ? '⇧' : ''}⌘$key' : 'Ctrl+${alt ? 'Alt+' : ''}${shift ? 'Shift+' : ''}$key';
}
