import 'package:flutter/material.dart';

import '../../app/theme/tokens.dart';
import '../../core/models/document_manifest.dart';
import '../../shared/widgets/dialogs.dart';
import '../../shared/widgets/tool_button.dart';
import 'audio_controller.dart';

/// Top-bar audio controls: Record, the recordings list, and while
/// recording a pill with the time, a level meter, Pause and Stop.
class AudioTopBarControls extends StatelessWidget {
  const AudioTopBarControls({super.key, required this.audio, required this.recordings, required this.shortcut});

  final AudioController audio;
  final List<AudioRecording> recordings;

  /// Shortcut label for Record, e.g. ⌥⌘R.
  final String shortcut;

  @override
  Widget build(BuildContext context) {
    if (!audio.isAvailable) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        if (audio.isRecording) return _RecordingPill(audio: audio);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToolButton(
              icon: Icons.mic_none,
              tooltip: 'Record audio ($shortcut)',
              onPressed: () => startRecording(context, audio),
            ),
            if (recordings.isNotEmpty) _RecordingsMenu(audio: audio, recordings: recordings),
          ],
        );
      },
    );
  }
}

/// Starts recording, explaining a refusal.
Future<void> startRecording(BuildContext context, AudioController audio) async {
  try {
    await audio.startRecording();
  } on Exception catch (e) {
    if (context.mounted) showError(context, e);
  }
}

class _RecordingPill extends StatelessWidget {
  const _RecordingPill({required this.audio});
  final AudioController audio;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final paused = audio.state == RecorderState.paused;
    return Container(
      height: 30,
      padding: const EdgeInsets.only(left: 10, right: 2),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(paused ? Icons.pause : Icons.fiber_manual_record, size: 12, color: c.danger),
          const SizedBox(width: 6),
          Text(
            paused ? 'Paused ${formatDuration(audio.elapsed)}' : formatDuration(audio.elapsed),
            style: context.text.labelMedium?.copyWith(
              color: c.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          _LevelMeter(level: paused ? 0 : audio.level, color: c.danger, track: c.border),
          const SizedBox(width: 4),
          ToolButton(
            icon: paused ? Icons.mic : Icons.pause,
            tooltip: paused ? 'Resume recording' : 'Pause recording',
            size: 26,
            iconSize: 16,
            onPressed: paused ? audio.resumeRecording : audio.pauseRecording,
          ),
          ToolButton(
            icon: Icons.stop_rounded,
            tooltip: 'Stop recording',
            size: 26,
            iconSize: 18,
            color: c.danger,
            onPressed: audio.stopRecording,
          ),
        ],
      ),
    );
  }
}

class _LevelMeter extends StatelessWidget {
  const _LevelMeter({required this.level, required this.color, required this.track});
  final double level;
  final Color color;
  final Color track;

  @override
  Widget build(BuildContext context) {
    // Five bars that light up with the loudness.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          Container(
            width: 3,
            height: 6.0 + i * 2.5,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(color: level > i / 5 ? color : track, borderRadius: BorderRadius.circular(1.5)),
          ),
      ],
    );
  }
}

class _RecordingsMenu extends StatelessWidget {
  const _RecordingsMenu({required this.audio, required this.recordings});
  final AudioController audio;
  final List<AudioRecording> recordings;

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        for (final r in recordings.reversed)
          SubmenuButton(
            leadingIcon: const Icon(Icons.graphic_eq, size: 18),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const Icon(Icons.play_arrow, size: 18),
                onPressed: () => _play(context, r),
                child: const Text('Play'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.edit_outlined, size: 18),
                onPressed: () => _rename(context, r),
                child: const Text('Rename…'),
              ),
              MenuItemButton(
                leadingIcon: Icon(Icons.delete_outline, size: 18, color: context.colors.danger),
                onPressed: () => _delete(context, r),
                child: Text('Delete…', style: TextStyle(color: context.colors.danger)),
              ),
            ],
            child: Text('${r.title}   ${formatDuration(r.duration)}'),
          ),
      ],
      builder: (context, controller, _) => ToolButton(
        icon: Icons.library_music_outlined,
        tooltip: 'Recordings (${recordings.length})',
        onPressed: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Future<void> _play(BuildContext context, AudioRecording r) async {
    try {
      await audio.play(r);
    } on Exception catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _rename(BuildContext context, AudioRecording r) async {
    final title = await showTextInputDialog(
      context,
      title: 'Rename Recording',
      initial: r.title,
      confirmLabel: 'Rename',
    );
    if (title != null) audio.rename(r, title);
  }

  Future<void> _delete(BuildContext context, AudioRecording r) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete “${r.title}”?',
      message: 'The audio is removed from this notebook. Ink written during it stays.',
      confirmLabel: 'Delete Recording',
      destructive: true,
    );
    if (ok) await audio.delete(r);
  }
}

/// Floating player for the recording being played.
class AudioPlayerBar extends StatelessWidget {
  const AudioPlayerBar({super.key, required this.audio});
  final AudioController audio;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final r = audio.current;
        if (r == null) return const SizedBox.shrink();
        final c = context.colors;
        final total = r.duration.inMilliseconds;
        final at = audio.position.inMilliseconds.clamp(0, total == 0 ? 1 : total);
        return Material(
          color: c.surfaceRaised,
          elevation: 6,
          shadowColor: Colors.black38,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 440,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                ToolButton(
                  icon: audio.isPlaying ? Icons.pause : Icons.play_arrow,
                  tooltip: audio.isPlaying ? 'Pause' : 'Play',
                  onPressed: audio.togglePlayback,
                ),
                ToolButton(
                  icon: Icons.replay_10,
                  tooltip: 'Back 10 seconds',
                  iconSize: 18,
                  onPressed: () => audio.seek(audio.position - const Duration(seconds: 10)),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 90,
                  child: Text(
                    r.title,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelMedium?.copyWith(color: c.textPrimary),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: SliderComponentShape.noOverlay,
                    ),
                    child: Slider(
                      value: at.toDouble(),
                      max: (total == 0 ? 1 : total).toDouble(),
                      onChanged: (v) => audio.seek(Duration(milliseconds: v.round())),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${formatDuration(audio.position)} / ${formatDuration(r.duration)}',
                  style: context.text.labelSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
                ToolButton(icon: Icons.close, tooltip: 'Close player', iconSize: 16, onPressed: audio.stopPlayback),
              ],
            ),
          ),
        );
      },
    );
  }
}
