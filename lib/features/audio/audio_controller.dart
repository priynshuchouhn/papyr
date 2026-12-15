import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/errors/app_exception.dart';
import '../../core/models/document_manifest.dart';
import '../../core/services/audio_service.dart';
import '../../core/utils/ids.dart';
import '../drawing/model/stroke.dart';
import '../editor/application/notebook_session.dart';

enum RecorderState { idle, recording, paused }

/// Recording and playback for one open notebook.
///
/// While recording, ink written is stamped with the moment of the
/// recording ([stampNow]); tapping that ink later plays from there.
class AudioController extends ChangeNotifier {
  AudioController(
    this._session,
    this._audio, {
    DateTime Function()? clock,
    this._tick = const Duration(milliseconds: 100),
  }) : _clock = clock ?? DateTime.now;

  final NotebookSession _session;
  final AudioService _audio;
  final DateTime Function() _clock;
  final Duration _tick;

  bool get isAvailable => _audio.isAvailable;

  // ------------------------------------------------------------ recording

  RecorderState _state = RecorderState.idle;
  RecorderState get state => _state;
  bool get isRecording => _state != RecorderState.idle;

  String? _recordingId;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  Duration _pausedFor = Duration.zero;
  double _level = 0;

  /// Microphone loudness 0–1 while recording.
  double get level => _level;

  /// How long the running recording is so far (not counting pauses).
  Duration get elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    final now = _pausedAt ?? _clock();
    final d = now.difference(start) - _pausedFor;
    return d.isNegative ? Duration.zero : d;
  }

  /// The moment of the running recording that ink written now belongs to.
  AudioStamp? stampNow() {
    final id = _recordingId;
    if (id == null || _state != RecorderState.recording) return null;
    return AudioStamp(id, elapsed.inMilliseconds);
  }

  Timer? _ticker;

  Future<void> startRecording() async {
    if (isRecording) return;
    await stopPlayback();
    final id = newId();
    await _audio.start(_session.newAudioFile(id).path);
    _recordingId = id;
    _startedAt = _clock();
    _pausedAt = null;
    _pausedFor = Duration.zero;
    _state = RecorderState.recording;
    _startTicker();
    notifyListeners();
  }

  Future<void> pauseRecording() async {
    if (_state != RecorderState.recording) return;
    await _audio.pause();
    _pausedAt = _clock();
    _state = RecorderState.paused;
    _level = 0;
    notifyListeners();
  }

  Future<void> resumeRecording() async {
    if (_state != RecorderState.paused) return;
    await _audio.resume();
    _pausedFor += _clock().difference(_pausedAt!);
    _pausedAt = null;
    _state = RecorderState.recording;
    notifyListeners();
  }

  /// Ends the recording and keeps it with the notebook.
  Future<AudioRecording?> stopRecording() async {
    final id = _recordingId;
    if (id == null) return null;
    final length = elapsed;
    Duration measured;
    try {
      measured = await _audio.stop();
    } on AppException {
      measured = Duration.zero;
    }
    final started = _startedAt!;
    _reset();
    final recording = AudioRecording(
      id: id,
      title: 'Recording ${_session.recordings.length + 1}',
      createdAt: started,
      duration: measured > Duration.zero ? measured : length,
    );
    if (_session.isOpen) _session.addRecording(recording);
    notifyListeners();
    return recording;
  }

  void _reset() {
    _ticker?.cancel();
    _ticker = null;
    _recordingId = null;
    _startedAt = null;
    _pausedAt = null;
    _pausedFor = Duration.zero;
    _state = RecorderState.idle;
    _level = 0;
  }

  // ------------------------------------------------------------- playback

  AudioRecording? _playing;
  Duration _position = Duration.zero;
  bool _isPlaying = false;

  /// The recording loaded in the player, playing or paused.
  AudioRecording? get current => _playing;
  Duration get position => _position;
  bool get isPlaying => _isPlaying;

  Future<void> play(AudioRecording recording, {Duration at = Duration.zero}) async {
    if (isRecording) return;
    final file = _session.audioFile(recording);
    if (!await file.exists()) {
      throw const AudioException('This recording’s audio file is missing.');
    }
    await _audio.play(file.path, at: at);
    _playing = recording;
    _position = at;
    _isPlaying = true;
    _startTicker();
    notifyListeners();
  }

  /// Plays from the moment some ink was written.
  Future<bool> playFrom(AudioStamp stamp) async {
    final r = _session.recordingById(stamp.recording);
    if (r == null) return false;
    // Start a moment before, so the sentence that led to the ink is heard.
    final at = Duration(milliseconds: stamp.ms) - const Duration(seconds: 2);
    await play(r, at: at.isNegative ? Duration.zero : at);
    return true;
  }

  Future<void> togglePlayback() async {
    final r = _playing;
    if (r == null) return;
    if (_isPlaying) {
      await _audio.pausePlayback();
      _isPlaying = false;
      notifyListeners();
    } else {
      await play(r, at: _position >= r.duration ? Duration.zero : _position);
    }
  }

  Future<void> seek(Duration at) async {
    final r = _playing;
    if (r == null) return;
    final clamped = at.isNegative ? Duration.zero : (at > r.duration ? r.duration : at);
    await _audio.seek(clamped);
    _position = clamped;
    notifyListeners();
  }

  Future<void> stopPlayback() async {
    if (_playing == null) return;
    await _audio.stopPlayback();
    _playing = null;
    _isPlaying = false;
    _position = Duration.zero;
    if (!isRecording) {
      _ticker?.cancel();
      _ticker = null;
    }
    notifyListeners();
  }

  /// Deletes a recording; stops it first if it is playing.
  Future<void> delete(AudioRecording r) async {
    if (_playing?.id == r.id) await stopPlayback();
    await _session.deleteRecording(r.id);
    notifyListeners();
  }

  void rename(AudioRecording r, String title) {
    _session.renameRecording(r.id, title);
    if (_playing?.id == r.id) _playing = _session.recordingById(r.id);
    notifyListeners();
  }

  // --------------------------------------------------------------- ticker

  void _startTicker() {
    _ticker ??= Timer.periodic(_tick, (_) => _poll());
  }

  bool _polling = false;

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      if (_state == RecorderState.recording) _level = await _audio.level();
      if (_playing != null) {
        final p = await _audio.playback();
        if (p != null) {
          _position = p.position;
          _isPlaying = p.playing;
        } else {
          _isPlaying = false;
        }
      }
      if (!isRecording && !_isPlaying) {
        _ticker?.cancel();
        _ticker = null;
      }
      notifyListeners();
    } on AppException {
      // A failed poll leaves the last known state.
    } finally {
      _polling = false;
    }
  }

  /// Ends any recording (keeping it) and playback; call before the notebook
  /// closes.
  Future<void> shutDown() async {
    if (isRecording) await stopRecording();
    await stopPlayback();
    _ticker?.cancel();
    _ticker = null;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// `1:05`, `12:40`, `1:02:03`.
String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}
