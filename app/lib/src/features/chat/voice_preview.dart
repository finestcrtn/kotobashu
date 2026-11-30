import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/debug/debug_log.dart';
import '../../core/platform/app_platform.dart';
import '../../core/speech/speech_service.dart';
import '../../core/speech/voice_catalog.dart';

/// Directory where generated voice preview clips are stored.
///
/// **Previews are generated, not bundled.** Shipping 10 audio files in the
/// bundle wasted 940 KB and, worse, the Ogg-vs-WAV format war meant one
/// platform's previews were always broken. Generating them from the TTS
/// engine on first launch guarantees the format is the one that platform
/// can actually play, because it is the format the TTS path already uses.
/// Android has no ffmpeg either, so previews stay WAV there (as on Windows
/// and macOS). Only Linux uses ffmpeg-encoded OGG.
String get _previewExt => (Platform.isWindows ||
        Platform.isMacOS ||
        AppPlatform.isAndroid)
    ? 'wav'
    : 'ogg';

Future<Directory> voicePreviewDir() async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'voice_previews'));
  await dir.create(recursive: true);
  return dir;
}

/// True when every voice has a preview clip on disk.
Future<bool> voicePreviewsPresent(int voiceCount) async {
  final dir = await voicePreviewDir();
  for (var i = 0; i < voiceCount; i++) {
    final v = voiceById(i);
    final name = v?.name.toLowerCase() ?? 'voice_$i';
    final ext = _previewExt;
    if (!File(p.join(dir.path, '$name.$ext')).existsSync()) return false;
  }
  return true;
}

/// Generates a preview clip for every voice, using [tts].
///
/// Each clip says "これが私の声です" at 0.8 speed. Missing clips are
/// regenerated; existing ones are skipped. Returns the number generated.
Future<int> generateVoicePreviews(SpeechService tts, int voiceCount) async {
  final dir = await voicePreviewDir();
  var generated = 0;
  for (var i = 0; i < voiceCount; i++) {
    final v = voiceById(i);
    final name = v?.name.toLowerCase() ?? 'voice_$i';
    final ext = _previewExt;
    final path = p.join(dir.path, '$name.$ext');
    if (File(path).existsSync()) continue;
    final ok = await tts.synthesizePreview(i, 'これが私の声です', path, speed: 0.8);
    if (ok) generated++;
    DebugLog.log('TTS-PREVIEW', 'voice $i ($name): ${ok ? "generated" : "FAILED"}');
  }
  return generated;
}

/// Plays the generated sample clip for a voice.
class VoicePreviewPlayer {
  final AudioPlayer _player = AudioPlayer();
  final Map<int, File> _files = {};
  int? _playing;
  String? lastError;

  int? get playing => _playing;

  Future<File?> _materialise(int voiceId) async {
    final cached = _files[voiceId];
    if (cached != null && cached.existsSync()) return cached;

    final dir = await voicePreviewDir();
    final name = voiceById(voiceId)?.name.toLowerCase() ?? 'voice_$voiceId';
    final ext = _previewExt;
    final file = File(p.join(dir.path, '$name.$ext'));
    if (!file.existsSync()) return null;
    _files[voiceId] = file;
    return file;
  }

  Future<void> toggle(int voiceId) async {
    lastError = null;
    if (_playing == voiceId) {
      await stop();
      return;
    }
    await stop();
    try {
      final file = await _materialise(voiceId);
      if (file == null) {
        lastError = 'Preview not generated yet';
        return;
      }
      await _player.play(DeviceFileSource(file.path));
      _playing = voiceId;
      DebugLog.log('TTS-PREVIEW', 'sid=$voiceId ${p.basename(file.path)}');
    } catch (e) {
      lastError = '$e';
      DebugLog.log('TTS-PREVIEW', 'sid=$voiceId FAILED: $e');
    }
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
    _playing = null;
  }

  Future<void> dispose() async {
    await stop();
    await _player.dispose();
    _files.clear();
  }
}

IconData previewIconFor(int voiceId, int? playing) =>
    playing == voiceId
        ? Icons.stop_circle_outlined
        : Icons.play_circle_outline_rounded;

String previewTooltipFor(int voiceId, int? playing) {
  final name = voiceById(voiceId)?.name ?? 'Voice $voiceId';
  return playing == voiceId ? 'Stop preview' : 'Hear $name';
}

