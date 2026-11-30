import 'dart:io';

import 'package:audioplayers/audioplayers.dart';

import '../../core/debug/debug_log.dart';
import '../../core/speech/edge_audio_file.dart';
import '../../core/speech/edge_tts_client.dart';
import '../../core/speech/voice_catalog.dart';

/// The phrase every online persona says when auditioned. Generated on tap —
/// there are no bundled clips for online voices, because they come from a
/// service and a shipped file would go stale the moment Microsoft updates a
/// voice.
const String kOnlinePreviewPhrase = 'This is my voice.';

/// Auditions Edge personas by synthesizing a short clip on demand.
///
/// Three edge cases shape this class:
///   * the service occasionally drops a connection under rapid requests, so a
///     failed tap retries once before giving up;
///   * a user can tap a second voice while the first request is in flight, so
///     an epoch counter discards stale results instead of playing the wrong
///     voice over the new one;
///   * leaving the page stops playback, closes the HTTP client and removes the
///     temp file — no audio keeps talking behind the settings screen.
class OnlineVoicePreviewPlayer {
  OnlineVoicePreviewPlayer({this._fetch})
      : _client = _fetch == null ? EdgeTtsClient() : null;

  final EdgeTtsClient? _client;
  final Future<EdgeTtsAudio> Function(String voice, double speed)? _fetch;
  final AudioPlayer _player = AudioPlayer();

  int _epoch = 0;
  String? _playing;
  String? _generating;
  bool _busy = false;
  File? _file;
  String? lastError;

  String? get playing => _playing;
  String? get generating => _generating;
  bool get busy => _busy;

  Future<EdgeTtsAudio> _synthesize(String voice, double speed) {
    final fetch = _fetch;
    if (fetch != null) return fetch(voice, speed);
    return _client!.synthesize(
      kOnlinePreviewPhrase,
      lang: 'en',
      speed: speed,
      voice: voice,
    );
  }

  Future<void> _halt() async {
    try {
      await _player.stop();
    } catch (_) {}
    final old = _file;
    _file = null;
    if (old != null) {
      try {
        if (old.existsSync()) old.deleteSync();
      } catch (_) {}
    }
    _playing = null;
    _generating = null;
    _busy = false;
  }

  /// Plays [voice], or stops it if it is already playing.
  Future<void> toggle(String voice, {double speed = kDefaultSpeechSpeed}) async {
    lastError = null;
    if (_playing == voice) {
      await stop();
      return;
    }
    final myEpoch = ++_epoch;
    await _halt();
    if (myEpoch != _epoch) return;
    _busy = true;
    _generating = voice;
    try {
      EdgeTtsAudio audio;
      try {
        audio = await _synthesize(voice, speed);
      } catch (first) {
        DebugLog.log('TTS-PREVIEW', 'online retry after $first');
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (myEpoch != _epoch) return;
        audio = await _synthesize(voice, speed);
      }
      if (myEpoch != _epoch) return;
      if (audio.mp3.isEmpty) {
        lastError = 'No audio returned';
        return;
      }
      final path = await writeEdgeAudioForPlayback(
        audio.mp3,
        name: 'kotoba_edge_preview_${_epoch}',
      );
      if (myEpoch != _epoch) return;
      _file = File(path);
      await _player.play(DeviceFileSource(path));
      _playing = voice;
      DebugLog.log('TTS-PREVIEW', 'online $voice ${audio.mp3.length} bytes');
    } catch (e) {
      lastError = '$e';
      DebugLog.log('TTS-PREVIEW', 'online $voice FAILED: $e');
    } finally {
      if (myEpoch == _epoch) {
        _busy = false;
        _generating = null;
      }
    }
  }

  Future<void> stop() async {
    _epoch++;
    await _halt();
  }

  Future<void> dispose() async {
    _epoch++;
    await _halt();
    await _player.dispose();
    await _client?.close();
    final file = _file;
    if (file != null) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      _file = null;
    }
  }
}
