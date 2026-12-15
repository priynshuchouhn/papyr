import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Window chrome integration.
///
/// On macOS the Flutter view extends under a transparent title bar, so the
/// app draws its own top bars and must leave room for the traffic lights and
/// forward drags to the window. On Windows the native title bar is kept.
abstract interface class WindowService {
  /// Space reserved at the top of the leading-most bar (traffic lights).
  EdgeInsets get titleBarInsets;

  /// Height of the window's top drag area drawn by the app.
  double get topBarHeight;

  /// Whether the app draws the title bar itself (and so must make it drag
  /// and zoom the window).
  bool get drawsTitleBar;

  void startDrag();
  void toggleMaximize();
}

class MacWindowService implements WindowService {
  const MacWindowService();

  static const _channel = MethodChannel('papyr/window');

  @override
  bool get drawsTitleBar => true;

  @override
  EdgeInsets get titleBarInsets => const EdgeInsets.only(left: 78, top: 0);

  @override
  double get topBarHeight => 52;

  @override
  void startDrag() => _channel.invokeMethod<void>('startDrag').ignore();

  @override
  void toggleMaximize() => _channel.invokeMethod<void>('zoom').ignore();
}

class NativeTitleBarWindowService implements WindowService {
  const NativeTitleBarWindowService();

  @override
  bool get drawsTitleBar => false;

  @override
  EdgeInsets get titleBarInsets => EdgeInsets.zero;

  @override
  double get topBarHeight => 48;

  @override
  void startDrag() {}

  @override
  void toggleMaximize() {}
}

WindowService createWindowService() =>
    Platform.isMacOS ? const MacWindowService() : const NativeTitleBarWindowService();
