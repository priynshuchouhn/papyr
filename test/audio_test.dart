import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/database/app_database.dart';
import 'package:papyr/core/errors/app_exception.dart';
import 'package:papyr/core/filesystem/app_paths.dart';
import 'package:papyr/core/filesystem/document_store.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/core/models/document_manifest.dart';
import 'package:papyr/core/models/page_spec.dart';
import 'package:papyr/core/services/audio_service.dart';
import 'package:papyr/core/services/save_coordinator.dart';
import 'package:papyr/features/audio/audio_controller.dart';
import 'package:papyr/features/drawing/model/stroke.dart';
import 'package:papyr/features/drawing/tools/tool_settings.dart';
import 'package:papyr/features/editor/application/notebook_session.dart';
import 'package:papyr/features/library/data/library_repository.dart';
import 'package:papyr/features/search/search_repository.dart';

/// Writes a file on start, like the real recorder; plays nothing.
class _FakeAudio implements AudioService {
  final calls = <String>[];
  String? playedPath;
  Duration playedAt = Duration.zero;
  bool deny = false;

  @override
  bool get isAvailable => true;
  @override
  Future<String> permission() async => deny ? 'denied' : 'granted';
  @override
  Future<void> start(String path) async {
    if (deny) throw const AudioException('no mic', denied: true);
    calls.add('start');
    await File(path).create(recursive: true);
    await File(path).writeAsBytes([1, 2, 3]);
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<Duration> stop() async {
    calls.add('stop');
    return Duration.zero; // falls back to the controller's clock
  }

  @override
  Future<double> level() async => 0.5;
  @override
  Future<void> play(String path, {Duration at = Duration.zero}) async {
    playedPath = path;
    playedAt = at;
  }

  @override
  Future<void> pausePlayback() async {}
  @override
  Future<void> stopPlayback() async => playedPath = null;
  @override
  Future<void> seek(Duration at) async => playedAt = at;
  @override
  Future<PlaybackState?> playback() async => null;
}

void main() {
  test('recordings and stroke stamps survive JSON; bad entries are dropped', () {
    final r = AudioRecording(
      id: 'r1',
      title: 'Lecture',
      createdAt: DateTime(2026, 3, 1, 9),
      duration: const Duration(minutes: 3, seconds: 5),
    );
    final m = DocumentManifest(
      id: 'd',
      kind: DocumentKind.notebook,
      title: 'T',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      pages: const [],
      recordings: [r],
    );
    final json = m.toJson();
    json['recordings'] = <Object?>[
      ...json['recordings']! as List,
      {'id': '../escape', 'createdAt': '2026-01-01T00:00:00Z'},
      {'id': 'x'},
      'junk',
    ];
    expect(DocumentManifest.fromJson(json).recordings, [r]);
    expect(DocumentManifest.fromJson(m.copyWith(recordings: []).toJson()).recordings, isEmpty);

    final s = Stroke(
      id: 's',
      tool: StrokeTool.pen,
      color: 0xff000000,
      width: 2,
      points: Float32List.fromList([0, 0, .5, 1, 1, .5]),
      audio: const AudioStamp('r1', 4200),
    );
    expect(Stroke.fromJson(s.toJson()).audio, const AudioStamp('r1', 4200));
    expect(InkCodec.fromData(InkCodec.toData([s])).single.audio, const AudioStamp('r1', 4200));
    expect(s.translated(const Offset(5, 5)).audio, s.audio);
    expect(AudioStamp.fromJson(['r1', -3]), isNull);
    expect(formatDuration(const Duration(minutes: 1, seconds: 5)), '1:05');
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });

  group('with a notebook', () {
    late Directory tmp;
    late AppDatabase db;
    late DocumentStore store;
    late LibraryRepository repo;
    late NotebookSession session;
    late _FakeAudio fake;
    late AudioController audio;
    var now = DateTime(2026, 5, 1, 10);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('papyr_audio_test');
      final paths = AppPaths(tmp);
      await paths.ensureCreated();
      db = AppDatabase.inMemory();
      store = DocumentStore(paths);
      repo = LibraryRepository(db, store, SearchRepository(db));
      final id = await repo.createNotebook(
        title: 'Biology',
        width: 600,
        height: 800,
        background: const PageBackground(style: PaperStyle.ruled),
      );
      session = NotebookSession(
        documentId: id,
        store: store,
        library: repo,
        saves: SaveCoordinator(),
        tools: ToolSettings(),
        renderThumbnails: false,
        autosaveDelay: const Duration(milliseconds: 20),
        autosaveMaxDelay: const Duration(milliseconds: 100),
      );
      await session.open();
      await session.loadInk(session.pages.first.id);
      fake = _FakeAudio();
      now = DateTime(2026, 5, 1, 10);
      audio = AudioController(session, fake, clock: () => now, tick: const Duration(hours: 1));
      session.drawing.audioClock = audio.stampNow;
    });

    tearDown(() async {
      audio.dispose();
      await session.close();
      await db.close();
      await tmp.delete(recursive: true);
    });

    void draw(Offset from) {
      final d = session.drawing;
      final page = session.pages.first.id;
      d.pointerDown(page, from, kind: PointerDeviceKind.mouse, time: Duration.zero);
      for (var i = 1; i <= 6; i++) {
        d.pointerMove(page, from + Offset(i * 10.0, i * 3.0), time: Duration(milliseconds: i * 8));
      }
      d.pointerUp(page, from + const Offset(60, 18));
    }

    test('ink written while recording is stamped; pauses are not counted', () async {
      draw(const Offset(50, 50));
      await audio.startRecording();
      now = now.add(const Duration(seconds: 12));
      draw(const Offset(50, 150));
      await audio.pauseRecording();
      now = now.add(const Duration(minutes: 5));
      draw(const Offset(50, 250)); // paused: not linked
      await audio.resumeRecording();
      now = now.add(const Duration(seconds: 8));
      draw(const Offset(50, 350));
      now = now.add(const Duration(seconds: 1));
      final r = (await audio.stopRecording())!;

      expect(fake.calls, ['start', 'pause', 'resume', 'stop']);
      expect(r.duration, const Duration(seconds: 21));
      expect(r.title, 'Recording 1');
      final strokes = session.drawing.store.inkFor(session.pages.first.id)!.strokes;
      expect(strokes.map((s) => s.audio), [null, AudioStamp(r.id, 12000), null, AudioStamp(r.id, 20000)]);

      // Kept with the notebook.
      await session.flush();
      final manifest = await store.readManifest(session.documentId);
      expect(manifest.recordings.single.id, r.id);
      expect(await session.audioFile(r).exists(), isTrue);
    });

    test('selected ink plays from shortly before it was written', () async {
      await audio.startRecording();
      now = now.add(const Duration(seconds: 30));
      draw(const Offset(80, 80));
      final r = (await audio.stopRecording())!;
      session.drawing.selectAll(session.pages.first.id);
      final stamp = session.drawing.selectionAudio!;
      expect(stamp, AudioStamp(r.id, 30000));
      expect(await audio.playFrom(stamp), isTrue);
      expect(fake.playedPath, session.audioFile(r).path);
      expect(fake.playedAt, const Duration(seconds: 28));
      expect(audio.current, r);

      await audio.seek(const Duration(hours: 2));
      expect(audio.position, r.duration, reason: 'seeking is clamped to the recording');
      await audio.stopPlayback();
      expect(audio.current, isNull);
    });

    test('rename and delete; deleted recordings are not played', () async {
      await audio.startRecording();
      now = now.add(const Duration(seconds: 4));
      draw(const Offset(80, 80));
      final r = (await audio.stopRecording())!;
      audio.rename(r, '  Week 3 lecture ');
      expect(session.recordings.single.title, 'Week 3 lecture');
      audio.rename(r, '   ');
      expect(session.recordings.single.title, 'Week 3 lecture');

      final file = session.audioFile(r);
      await audio.delete(session.recordings.single);
      expect(session.recordings, isEmpty);
      expect(await file.exists(), isFalse);
      expect(await audio.playFrom(AudioStamp(r.id, 1000)), isFalse);
    });

    test('a refused microphone leaves nothing behind', () async {
      fake.deny = true;
      await expectLater(audio.startRecording(), throwsA(isA<AudioException>()));
      expect(audio.isRecording, isFalse);
      draw(const Offset(80, 80));
      expect(session.drawing.store.inkFor(session.pages.first.id)!.strokes.single.audio, isNull);
      expect(session.recordings, isEmpty);
    });

    test('closing the notebook keeps a recording that is still running', () async {
      await audio.startRecording();
      now = now.add(const Duration(seconds: 9));
      await audio.shutDown();
      expect(session.recordings.single.duration, const Duration(seconds: 9));
    });
  });
}
