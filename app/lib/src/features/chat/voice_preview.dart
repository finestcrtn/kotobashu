import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../core/speech/voice_catalog.dart';

/// Plays the bundled sample clip for a voice so it can be heard before it is
/// chosen.
///
/// The clips are pre-rendered at the default speed (see `tool/voice_probe.dart`),
/// which is deliberate: this is a *voice* preview, and generating live would
/// make an audition cost seconds per tap and would let a preview sound different
/// from the speed the user has selected.
///
/// One player, one clip at a time. Tapping the currently-playing row stops it
/// rather than restarting, so the button is a real toggle and there is never
/// two voices talking over each other.
class VoicePreviewPlayer {
  final AudioPlayer _player = AudioPlayer();

  int? _playing;

  /// Which voice is sounding, or null when nothing is.
  int? get playing => _playing;

  /// Asset path for [voiceId], e.g. `assets/voice_previews/nao.wav`.
  ///
  /// Named after the voice rather than numbered, so the assets folder is
  /// self-describing and a re-recorded clip is obvious in a diff.
  static String assetFor(int voiceId) {
    final v = voiceById(voiceId);
    final name = v?.name.toLowerCase() ?? 'voice_$voiceId';
    return 'assets/voice_previews/$name.wav';
  }

  /// Plays [voiceId], or stops it if it is already the one playing.
  Future<void> toggle(int voiceId) async {
    if (_playing == voiceId) {
      await stop();
      return;
    }
    await stop();
    final source = await rootBundle.load(assetFor(voiceId));
    await _player.play(BytesSource(source.buffer.asUint8List()));
    _playing = voiceId;
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {
      // Stopping an already-stopped player must not break the tap handler.
    }
    _playing = null;
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
  }
}

/// Icon for a row: play when idle, stop when this voice is sounding.
IconData previewIconFor(int voiceId, int? playing) =>
    playing == voiceId
        ? Icons.stop_circle_outlined
        : Icons.play_circle_outline_rounded;

/// Human label for a row's preview button, for screen readers and tooltips.
String previewTooltipFor(int voiceId, int? playing) {
  final name = voiceById(voiceId)?.name ?? 'Voice $voiceId';
  return playing == voiceId ? 'Stop preview' : 'Hear $name';
}

/// True when every voice in the catalog has its clip on disk. Used by a test so
/// a missing asset is a failing test rather than a silent tap that does nothing.
bool previewsAvailableOnDisk(String root) {
  for (final v in kVoices) {
    if (!File('$root/${VoicePreviewPlayer.assetFor(v.id)}').existsSync()) {
      return false;
    }
  }
  return true;
}
