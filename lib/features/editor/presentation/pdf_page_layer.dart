import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../pdf_viewer/pdf_page_renderer.dart';

/// Displays one PDF page, re-rendering at a resolution matched to the zoom
/// (debounced) while showing the previous render scaled in the meantime.
class PdfPageLayer extends StatefulWidget {
  const PdfPageLayer({super.key, required this.renderer, required this.pageIndex, required this.displayWidth});

  final PdfPageRenderer renderer;
  final int pageIndex;

  /// Width of the page on screen in logical pixels.
  final double displayWidth;

  @override
  State<PdfPageLayer> createState() => _PdfPageLayerState();
}

class _PdfPageLayerState extends State<PdfPageLayer> {
  ui.Image? _image;
  int _requestedWidth = 0;
  Timer? _debounce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule(immediate: _image == null);
  }

  @override
  void didUpdateWidget(PdfPageLayer old) {
    super.didUpdateWidget(old);
    if (old.pageIndex != widget.pageIndex || old.renderer != widget.renderer) {
      _image?.dispose();
      _image = null;
      _requestedWidth = 0;
    }
    _schedule(immediate: _image == null);
  }

  void _schedule({bool immediate = false}) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final target = PdfPageRenderer.bucketWidth(widget.displayWidth * dpr);
    if (target == _requestedWidth) return;
    _debounce?.cancel();
    if (immediate) {
      _load(target);
    } else {
      _debounce = Timer(const Duration(milliseconds: 160), () => _load(target));
    }
  }

  Future<void> _load(int width) async {
    _requestedWidth = width;
    final image = await widget.renderer.render(widget.pageIndex, width);
    if (!mounted || width != _requestedWidth) {
      image?.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      return const ColoredBox(
        color: Colors.white,
        child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    return RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
  }
}
