import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Crash-safe file writes.
///
/// Data is written to a sibling temporary file, flushed to disk and then
/// renamed over the destination. Renames are atomic on APFS and NTFS, so a
/// reader (or a crash) observes either the old file or the new one.
abstract final class AtomicFile {
  static Future<void> writeBytes(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    final raf = await tmp.open(mode: FileMode.write);
    try {
      await raf.writeFrom(bytes);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(target.path);
  }

  static Future<void> writeString(File target, String contents) => writeBytes(target, utf8.encode(contents));

  static Future<void> writeJson(File target, Object? json) => writeBytes(target, utf8.encode(jsonEncode(json)));

  /// Synchronous variant, used inside isolates that already run off the UI thread.
  static void writeBytesSync(File target, Uint8List bytes) {
    target.parent.createSync(recursive: true);
    final tmp = File('${target.path}.tmp');
    final raf = tmp.openSync(mode: FileMode.write);
    try {
      raf.writeFromSync(bytes);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    tmp.renameSync(target.path);
  }
}
