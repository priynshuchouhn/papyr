import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Native open/save panels, behind an interface so business logic and tests
/// do not depend on the plugin.
abstract interface class FilePickerService {
  /// Lets the user choose files with one of [extensions]. Returns local paths.
  Future<List<String>> pickFiles({required List<String> extensions, String? title, bool multiple = true});

  /// Lets the user choose a folder. Returns its path, or null if cancelled.
  Future<String?> pickDirectory({String? title});

  /// Asks for a destination and streams [source] there. Returns false if the
  /// user cancelled.
  Future<bool> saveFile({required File source, required String suggestedName, required String mimeType, String? title});
}

class NativeFilePickerService implements FilePickerService {
  const NativeFilePickerService();

  @override
  Future<List<String>> pickFiles({required List<String> extensions, String? title, bool multiple = true}) async {
    if (!multiple) {
      final file = await FilePicker.pickFile(dialogTitle: title, type: FileType.custom, allowedExtensions: extensions);
      return [?file?.path];
    }
    final files = await FilePicker.pickFiles(dialogTitle: title, type: FileType.custom, allowedExtensions: extensions);
    return [for (final f in files) ?f.path];
  }

  @override
  Future<String?> pickDirectory({String? title}) async {
    final uri = await FilePicker.pickDirectory(dialogTitle: title);
    return uri == null ? null : (uri.scheme == 'file' ? uri.toFilePath() : uri.path);
  }

  @override
  Future<bool> saveFile({
    required File source,
    required String suggestedName,
    required String mimeType,
    String? title,
  }) async {
    final uri = await FilePicker.saveFileFromStream(
      fileName: suggestedName,
      mimeType: mimeType,
      dialogTitle: title,
      data: source.openRead().map(Uint8List.fromList),
    );
    return uri != null;
  }
}
