// Short feedback chimes for CustomDrill (correct / wrong). Bundled as assets;
// Linux uses Ogg (its GStreamer setup has no WAV plug-in), everything else
// uses WAV, matching the app's own voice-preview format split.
library;

import 'dart:io';

import 'package:audioplayers/audioplayers.dart';

import '../../core/debug/debug_log.dart';

class DrillSounds {
  AudioPlayer? _correct;
  AudioPlayer? _wrong;

  String get _ext => Platform.isLinux ? 'ogg' : 'wav';

  Future<void> play(bool correct) async {
    try {
      final player = correct
          ? (_correct ??= AudioPlayer(playerId: 'custom_drill_correct'))
          : (_wrong ??= AudioPlayer(playerId: 'custom_drill_wrong'));
      await player.stop();
      await player.setReleaseMode(ReleaseMode.stop);
      final name = correct
          ? 'custom_drill_correct.$_ext'
          : 'custom_drill_wrong.$_ext';
      await player.play(AssetSource('sounds/$name'), volume: 0.7);
      DebugLog.log('DRILL-SOUND', name);
    } catch (e) {
      // Sound is polish, never a reason to break an answer.
      DebugLog.log('DRILL-SOUND', 'failed: $e');
    }
  }

  Future<void> dispose() async {
    try {
      await _correct?.dispose();
    } catch (_) {}
    try {
      await _wrong?.dispose();
    } catch (_) {}
    _correct = null;
    _wrong = null;
  }
}
