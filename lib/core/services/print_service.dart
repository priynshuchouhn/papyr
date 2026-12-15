import 'dart:io';

import 'package:flutter/services.dart';

import '../errors/app_exception.dart';

/// Sends a PDF to the system print panel.
abstract interface class PrintService {
  bool get isAvailable;

  /// Shows the print panel for [pdf]; true if it was printed (or saved
  /// from the panel), false if cancelled.
  Future<bool> printPdf(File pdf, {required String title});
}

/// NSPrintOperation through PDFKit (macOS).
class NativePrintService implements PrintService {
  const NativePrintService();

  static const _channel = MethodChannel('papyr/window');

  @override
  bool get isAvailable => Platform.isMacOS || Platform.isIOS;

  @override
  Future<bool> printPdf(File pdf, {required String title}) async {
    try {
      return await _channel.invokeMethod<bool>('printPdf', {'path': pdf.path, 'title': title}) ?? false;
    } on PlatformException catch (e) {
      throw ExportException(e.message ?? 'Printing is not available.');
    }
  }
}
