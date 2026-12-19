import 'dart:convert';
import 'dart:io';

import '../../app/config/app_config.dart';

/// A released version of the app, as its tag names it (`1.2.0`,
/// `1.2.0-beta.1`). Ordered the way semantic versions are: a beta comes
/// before the release it leads up to.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.numbers, this.pre);

  final List<int> numbers;

  /// The parts after the dash (`beta`, `1`); empty for a full release.
  final List<String> pre;

  bool get isPrerelease => pre.isNotEmpty;

  static AppVersion? tryParse(String text) {
    var s = text.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    final dash = s.indexOf('-');
    final core = dash < 0 ? s : s.substring(0, dash);
    final numbers = <int>[];
    for (final part in core.split('.')) {
      final n = int.tryParse(part);
      if (n == null || n < 0) return null;
      numbers.add(n);
    }
    if (numbers.isEmpty || numbers.length > 3) return null;
    while (numbers.length < 3) {
      numbers.add(0);
    }
    final pre = dash < 0 ? const <String>[] : s.substring(dash + 1).split('.');
    if (pre.any((p) => p.isEmpty)) return null;
    return AppVersion(numbers, pre);
  }

  @override
  int compareTo(AppVersion other) {
    for (var i = 0; i < 3; i++) {
      final d = numbers[i].compareTo(other.numbers[i]);
      if (d != 0) return d;
    }
    if (pre.isEmpty || other.pre.isEmpty) return (pre.isEmpty ? 1 : 0) - (other.pre.isEmpty ? 1 : 0);
    for (var i = 0; i < pre.length && i < other.pre.length; i++) {
      final a = int.tryParse(pre[i]), b = int.tryParse(other.pre[i]);
      final d = a != null && b != null
          ? a.compareTo(b)
          : a != null
          ? -1
          : b != null
          ? 1
          : pre[i].compareTo(other.pre[i]);
      if (d != 0) return d;
    }
    return pre.length.compareTo(other.pre.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  String toString() => numbers.join('.') + (pre.isEmpty ? '' : '-${pre.join('.')}');
}

/// A newer version that can be downloaded.
class UpdateInfo {
  const UpdateInfo({required this.version, required this.notes, required this.page, this.download});

  final String version;

  /// What changed, as written on the release page (plain text or Markdown).
  final String notes;

  /// The release page.
  final Uri page;

  /// The installer for this kind of device, when the release has one.
  final Uri? download;
}

enum UpdatePlatform {
  macos('-macOS.dmg'),
  windows('-Windows-setup.exe'),
  other(null);

  const UpdatePlatform(this.assetSuffix);
  final String? assetSuffix;

  static UpdatePlatform get current => Platform.isMacOS
      ? macos
      : Platform.isWindows
      ? windows
      : other;
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Downloads the text at an address. Replaced in tests.
typedef UpdateFetch = Future<String> Function(Uri uri);

/// Asks GitHub which versions of Papyr have been released. This is the only
/// thing Papyr ever asks the internet, and the request carries nothing but
/// the app's name.
class UpdateChecker {
  UpdateChecker({UpdateFetch? fetch, this.current = AppConfig.version, UpdatePlatform? platform})
    : _fetch = fetch ?? fetchFromGitHub,
      platform = platform ?? UpdatePlatform.current;

  final UpdateFetch _fetch;
  final String current;
  final UpdatePlatform platform;

  static final releases = Uri.https('api.github.com', '/repos/${AppConfig.repository}/releases', {'per_page': '30'});

  /// Addresses a release may point at; anything else is ignored.
  static const _trusted = 'https://github.com/${AppConfig.repository}/';

  /// The newest version after [current], or null when there is none.
  /// Someone on a beta is also offered newer betas; everyone else only
  /// full releases.
  Future<UpdateInfo?> check() async {
    final mine = AppVersion.tryParse(current);
    if (mine == null) throw UpdateCheckException('This build has no version number ($current).');
    final Object? json;
    try {
      json = jsonDecode(await _fetch(releases));
    } on UpdateCheckException {
      rethrow;
    } on FormatException {
      throw const UpdateCheckException('GitHub sent an answer Papyr could not read.');
    } catch (_) {
      throw const UpdateCheckException('Could not reach GitHub. Check your internet connection.');
    }
    if (json is! List) throw const UpdateCheckException('GitHub sent an answer Papyr could not read.');

    AppVersion? best;
    Map<String, Object?>? bestRelease;
    for (final r in json.whereType<Map<String, Object?>>()) {
      if (r['draft'] == true) continue;
      final v = AppVersion.tryParse('${r['tag_name']}');
      if (v == null) continue;
      if ((v.isPrerelease || r['prerelease'] == true) && !mine.isPrerelease) continue;
      if (v > mine && (best == null || v > best)) {
        best = v;
        bestRelease = r;
      }
    }
    if (best == null || bestRelease == null) return null;

    final page = _trustedUri(bestRelease['html_url']);
    if (page == null) return null;
    Uri? download;
    final suffix = platform.assetSuffix;
    final assets = bestRelease['assets'];
    if (suffix != null && assets is List) {
      for (final a in assets.whereType<Map<String, Object?>>()) {
        if ('${a['name']}'.endsWith(suffix)) download = _trustedUri(a['browser_download_url']);
      }
    }
    return UpdateInfo(
      version: best.toString(),
      notes: '${bestRelease['body'] ?? ''}'.trim(),
      page: page,
      download: download,
    );
  }

  static Uri? _trustedUri(Object? value) {
    if (value is! String || !value.startsWith(_trusted)) return null;
    return Uri.tryParse(value);
  }

  static Future<String> fetchFromGitHub(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = AppConfig.name;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response = await request.close().timeout(const Duration(seconds: 15));
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const UpdateCheckException('GitHub is busy. Try again in a little while.');
      }
      if (response.statusCode != 200) {
        throw UpdateCheckException('GitHub answered with an error (${response.statusCode}).');
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }
}
