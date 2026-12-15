import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';

/// Makes its background drag the window (custom title bar on macOS) and
/// double-click zoom it, matching native title bar behaviour.
class WindowDragArea extends ConsumerWidget {
  const WindowDragArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.watch(windowServiceProvider);
    // Nothing to drag where the system draws the title bar, or on iPad, and
    // the gestures would only slow down taps on buttons in the bar.
    if (!window.drawsTitleBar) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => window.startDrag(),
      onDoubleTap: window.toggleMaximize,
      child: child,
    );
  }
}
