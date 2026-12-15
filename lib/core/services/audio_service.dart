import 'dart:io';

import 'package:flutter/services.dart';

import '../errors/app_exception.dart';

/// Where playback is.
typedef PlaybackState = ({Duration position, Duration duration, bool playing});

/// Records to and plays back audio files (AAC in `.m4a`).
abstract interface class AudioService {
  bool get isAvailable;

  /// 'granted', 'ask' (not decided yet) or 'denied'.
  Future<String> permission();

  /// Starts recording to [path]; asks for the microphone the first time.
  Future<void> start(String path);
  Future<void> pause();
  Future<void> resume();

  /// Ends the recording and returns its length.
  Future<Duration> stop();

  /// Current loudness, 0–1.
  Future<double> level();

  Future<void> play(String path, {Duration at = Duration.zero});
  Future<void> pausePlayback();
  Future<void> stopPlayback();
  Future<void> seek(Duration at);
  Future<PlaybackState?> playback();
}

/// AVFoundation through the `papyr/audio` channel (macOS).
class NativeAudioService implements AudioService {
  const NativeAudioService();

  static const _channel = MethodChannel('papyr/audio');

  @override
  bool get isAvailable => Platform.isMacOS || Platform.isIOS;

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw AudioException(
        e.code == 'denied'
            ? 'Papyr is not allowed to use the microphone. Turn it on in System Settings › Privacy & Security › Microphone.'
            : (e.message ?? 'Audio is not available.'),
        denied: e.code == 'denied',
        cause: e,
      );
    }
  }

  static Duration _seconds(num? s) => Duration(microseconds: ((s ?? 0) * 1e6).round());

  @override
  Future<String> permission() async => await _call<String>('permission') ?? 'denied';

  @override
  Future<void> start(String path) => _call<Object>('start', {'path': path});

  @override
  Future<void> pause() => _call<Object>('pause');

  @override
  Future<void> resume() => _call<Object>('resume');

  @override
  Future<Duration> stop() async => _seconds(await _call<num>('stop'));

  @override
  Future<double> level() async => (await _call<num>('level'))?.toDouble() ?? 0;

  @override
  Future<void> play(String path, {Duration at = Duration.zero}) =>
      _call<Object>('play', {'path': path, 'at': at.inMicroseconds / 1e6});

  @override
  Future<void> pausePlayback() => _call<Object>('pausePlayback');

  @override
  Future<void> stopPlayback() => _call<Object>('stopPlayback');

  @override
  Future<void> seek(Duration at) => _call<Object>('seek', {'at': at.inMicroseconds / 1e6});

  @override
  Future<PlaybackState?> playback() async {
    final m = await _call<Map<Object?, Object?>>('playback');
    if (m == null) return null;
    return (
      position: _seconds(m['position'] as num?),
      duration: _seconds(m['duration'] as num?),
      playing: m['playing'] == true,
    );
  }
}

/// No audio (platforms without it, and tests).
class NoAudioService implements AudioService {
  const NoAudioService();
  @override
  bool get isAvailable => false;
  static Never _no() => throw const AudioException('Audio recording is not available on this device.');
  @override
  Future<String> permission() async => 'denied';
  @override
  Future<void> start(String path) async => _no();
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<Duration> stop() async => Duration.zero;
  @override
  Future<double> level() async => 0;
  @override
  Future<void> play(String path, {Duration at = Duration.zero}) async => _no();
  @override
  Future<void> pausePlayback() async {}
  @override
  Future<void> stopPlayback() async {}
  @override
  Future<void> seek(Duration at) async {}
  @override
  Future<PlaybackState?> playback() async => null;
}
