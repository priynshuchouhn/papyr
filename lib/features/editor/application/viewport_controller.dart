import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Implemented by the viewport widget to execute view commands.
abstract interface class ViewportDelegate {
  void applyZoom(double zoom, {Offset? focal});
  void showPage(int index);
  double fitWidthZoom();
}

/// View state of the editor (zoom, visible page) shared between the toolbar,
/// page strip and viewport.
class ViewportController extends ChangeNotifier {
  static const minZoom = 0.25;
  static const maxZoom = 6.0;
  static const _steps = [0.25, 0.33, 0.5, 0.67, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0];

  ViewportDelegate? delegate;
  double _zoom = 1;
  int _currentPage = 0;

  double get zoom => _zoom;
  int get currentPage => _currentPage;

  static double clampZoom(double z) => z.clamp(minZoom, maxZoom);

  /// Called by the viewport after it changed zoom.
  void reportZoom(double zoom) {
    if (zoom == _zoom) return;
    _zoom = zoom;
    notifyListeners();
  }

  void reportCurrentPage(int index) {
    if (index == _currentPage) return;
    _currentPage = index;
    notifyListeners();
  }

  void setZoom(double zoom, {Offset? focal}) => delegate?.applyZoom(clampZoom(zoom), focal: focal);

  void zoomIn() => setZoom(_steps.firstWhere((s) => s > _zoom + 0.001, orElse: () => maxZoom));

  void zoomOut() => setZoom(_steps.lastWhere((s) => s < _zoom - 0.001, orElse: () => minZoom));

  void actualSize() => setZoom(1);

  void fitWidth() {
    final d = delegate;
    if (d != null) setZoom(d.fitWidthZoom());
  }

  void goToPage(int index) => delegate?.showPage(math.max(0, index));
}
