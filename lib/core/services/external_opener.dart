import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// Opens URLs and local folders with the system handler.
abstract interface class ExternalOpener {
  Future<bool> openUrl(Uri uri);
  Future<bool> revealDirectory(Directory dir);
}

class SystemExternalOpener implements ExternalOpener {
  const SystemExternalOpener();

  static const _allowedSchemes = {'http', 'https', 'mailto'};

  @override
  Future<bool> openUrl(Uri uri) async {
    if (!_allowedSchemes.contains(uri.scheme)) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Future<bool> revealDirectory(Directory dir) => launchUrl(Uri.directory(dir.path));
}
