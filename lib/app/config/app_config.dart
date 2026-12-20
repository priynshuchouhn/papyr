/// Application constants.
abstract final class AppConfig {
  static const name = 'Papyr';

  /// Where releases are published (owner/name on GitHub); see
  /// lib/features/updates.
  static const repository = 'priynshuchouhn/papyr';

  /// The version shown in Settings. Release builds get it from the tag
  /// (`--dart-define=APP_VERSION=1.2.0-beta.1`, see .github/workflows/build.yml);
  /// keep the default in step with `version:` in pubspec.yaml.
  static const version = String.fromEnvironment('APP_VERSION', defaultValue: '1.1.1');
}
