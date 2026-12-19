import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/features/settings/settings_repository.dart';
import 'package:papyr/features/updates/update_checker.dart';
import 'package:papyr/features/updates/update_controller.dart';

const _repo = 'https://github.com/priynshuchouhn/papyr';

Map<String, Object?> release(String tag, {bool pre = false, bool draft = false, String? base}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': pre,
  'body': 'Notes for $tag',
  'html_url': '${base ?? _repo}/releases/tag/$tag',
  'assets': [
    for (final name in ['macOS.dmg', 'Windows-setup.exe', 'Windows-portable.zip', 'iPad.ipa'])
      {
        'name': 'Papyr-${tag.substring(1)}-$name',
        'browser_download_url': '${base ?? _repo}/releases/download/$tag/Papyr-${tag.substring(1)}-$name',
      },
  ],
};

UpdateChecker checker(
  List<Map<String, Object?>> releases, {
  String current = '1.0.0',
  UpdatePlatform platform = UpdatePlatform.macos,
}) => UpdateChecker(fetch: (_) async => jsonEncode(releases), current: current, platform: platform);

void main() {
  test('versions are ordered like semantic versions', () {
    AppVersion v(String s) => AppVersion.tryParse(s)!;
    expect(v('1.2.0') > v('1.1.9'), isTrue);
    expect(v('1.10.0') > v('1.9.0'), isTrue);
    expect(v('v2.0.0') > v('1.99.99'), isTrue);
    expect(v('1.0.0') > v('1.0.0-beta.2'), isTrue);
    expect(v('1.0.0-beta.10') > v('1.0.0-beta.2'), isTrue);
    expect(v('1.0.0-beta.1') > v('1.0.0-alpha.5'), isTrue);
    expect(v('1.0.0') > v('1.0.0+7'), isFalse);
    expect(AppVersion.tryParse('nightly'), isNull);
    expect(AppVersion.tryParse('1.x'), isNull);
  });

  test('the newest full release is offered, with the installer for this device', () async {
    final releases = [release('v1.1.0'), release('v1.2.0'), release('v1.0.0'), release('v1.3.0-beta.1', pre: true)];
    final mac = await checker(releases).check();
    expect(mac!.version, '1.2.0');
    expect(mac.notes, 'Notes for v1.2.0');
    expect('${mac.download}', '$_repo/releases/download/v1.2.0/Papyr-1.2.0-macOS.dmg');
    expect('${mac.page}', '$_repo/releases/tag/v1.2.0');

    final windows = await checker(releases, platform: UpdatePlatform.windows).check();
    expect('${windows!.download}', endsWith('Papyr-1.2.0-Windows-setup.exe'));

    final ipad = await checker(releases, platform: UpdatePlatform.other).check();
    expect(ipad!.download, isNull);
  });

  test('nothing is offered when this is the newest version', () async {
    expect(await checker([release('v1.0.0'), release('v0.9.0')]).check(), isNull);
    expect(await checker([]).check(), isNull);
    expect(await checker([release('v2.0.0', draft: true)]).check(), isNull);
  });

  test('betas are offered only to someone already on a beta', () async {
    final releases = [release('v1.0.0'), release('v1.1.0-beta.2', pre: true)];
    expect(await checker(releases).check(), isNull);
    expect((await checker(releases, current: '1.1.0-beta.1').check())!.version, '1.1.0-beta.2');
    expect((await checker(releases, current: '1.0.0-beta.1').check())!.version, '1.1.0-beta.2');
  });

  test('links that do not lead to the project are not followed', () async {
    expect(await checker([release('v1.5.0', base: 'https://example.com/evil')]).check(), isNull);
    final r = release('v1.5.0');
    (r['assets']! as List).cast<Map<String, Object?>>().first['browser_download_url'] =
        'https://example.com/Papyr-1.5.0-macOS.dmg';
    final info = await checker([r]).check();
    expect(info!.version, '1.5.0');
    expect(info.download, isNull);
  });

  test('a failed check says why', () async {
    Future<void> fails(UpdateFetch fetch, String part) async {
      await expectLater(
        UpdateChecker(fetch: fetch, current: '1.0.0').check(),
        throwsA(isA<UpdateCheckException>().having((e) => e.message, 'message', contains(part))),
      );
    }

    await fails((_) async => throw const SocketException('offline'), 'internet');
    await fails((_) async => '<html>', 'could not read');
    await fails((_) async => '{"message": "Not Found"}', 'could not read');
    await fails((_) async => throw const UpdateCheckException('GitHub is busy.'), 'busy');
  });

  group('controller', () {
    late AppDatabase db;
    late SettingsRepository settings;
    var now = DateTime(2026, 12, 19, 9);
    var asked = 0;

    UpdateController controller(List<Map<String, Object?>> releases, {bool offline = false}) => UpdateController(
      UpdateChecker(
        fetch: (_) async {
          asked++;
          if (offline) throw const SocketException('offline');
          return jsonEncode(releases);
        },
        current: '1.0.0',
        platform: UpdatePlatform.macos,
      ),
      settings,
      now: () => now,
    );

    setUp(() {
      db = AppDatabase.inMemory();
      settings = SettingsRepository(db);
      now = DateTime(2026, 12, 19, 9);
      asked = 0;
    });
    tearDown(() => db.close());

    test('the quiet check runs at most once a day', () async {
      final c = controller([release('v1.1.0')]);
      await c.checkIfDue();
      expect(c.status, UpdateStatus.available);
      expect(c.available!.version, '1.1.0');
      expect(asked, 1);

      final later = controller([release('v1.1.0')]);
      now = now.add(const Duration(hours: 5));
      await later.checkIfDue();
      expect(asked, 1);
      expect(later.status, UpdateStatus.idle);

      now = now.add(const Duration(hours: 20));
      await later.checkIfDue();
      expect(asked, 2);
      expect(later.status, UpdateStatus.available);
    });

    test('being offline is silent at launch, and tried again next time', () async {
      final c = controller([], offline: true);
      await c.checkIfDue();
      expect(c.status, UpdateStatus.idle);
      expect(c.error, isNull);
      await c.checkIfDue();
      expect(asked, 2);
    });

    test('a check asked for by hand reports the result', () async {
      final offline = controller([], offline: true);
      await offline.check();
      expect(offline.status, UpdateStatus.failed);
      expect(offline.error, contains('internet'));

      final current = controller([release('v1.0.0')]);
      var notified = 0;
      current.addListener(() => notified++);
      await current.check();
      expect(current.status, UpdateStatus.upToDate);
      expect(notified, 2);
    });

    test('the automatic check can be turned off and stays off', () async {
      await settings.save(const AppPreferences(checkForUpdates: false));
      expect((await settings.load()).checkForUpdates, isFalse);
      await settings.save(const AppPreferences());
      expect((await settings.load()).checkForUpdates, isTrue);
    });
  });
}
