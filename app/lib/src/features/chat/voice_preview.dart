import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/brain/../debug/debug_log.dart';
import '../../core/speech/voice_catalog.dart';

/// Plays the bundled sample clip for a voice so it can be heard before it is
/// chosen.
///
/// The clips are pre-rendered at the default speed (see `tool/voice_probe.dart`),
/// which is deliberate: this is a *voice* preview, and generating live would make
/// an audition cost seconds per tap and would let a preview sound different from
/// the speed the user has selected.
///
/// One player, one clip at a time. Tapping the currently-playing row stops it
/// rather than restarting, so the button is a real toggle and there is never
/// two voices talking over each other.
///
/// **Why the clip is written to a file before playing.** The obvious
/// `play(BytesSource(...))` does not work on Linux. audioplayers converts a byte
/// source to a temp file itself, but names it by a hash with **no extension**
/// and the Linux backend's `setSourceUrl` ignores the `mimeType` argument
/// entirely, so the GStreamer decoder gets an unidentifiable stream and plays
/// nothing — silently, with no error. Naming the file `.wav` ourselves and
/// using `DeviceFileSource` is what the TTS path already does successfully with
/// its OGG segments.
class VoicePreviewPlayer {
  final AudioPlayer _player = AudioPlayer();

  /// One materialised clip per voice, reused across toggles.
  final Map<int, File> _files = {};

  int? _playing;

  /// Which voice is sounding, or null when nothing is.
  int? get playing => _playing;

  /// Set when a tap failed, so the caller can say so instead of appearing inert.
  String? lastError;

  /// Asset path for [voiceId], e.g. `assets/voice_previews/nao.ogg`.
  ///
  /// Named after the voice rather than numbered, so the assets folder is
  /// self-describing and a re-recorded clip is obvious in a diff.
  ///
  /// **Ogg Vorbis, not WAV.** The clips were first shipped as WAV and every
  /// preview failed with `LinuxAudioError: Your GStreamer installation is
  /// missing a plug-in (gst-core-error-quark, Code: 12)`. Checked directly on
  /// this machine: `gst-inspect wavparse` is MISSING (it lives in
  /// gst-plugins-good) while `oggdemux` and `vorbisdec` are both present -- and
  /// Ogg Vorbis is what the TTS path already plays successfully for every reply.
  /// So the clips are encoded to Ogg, the one format demonstrably decodable
  /// here, with no new system dependency.
  static String assetFor(int voiceId) {
    final v = voiceById(voiceId);
    final name = v?.name.toLowerCase() ?? 'voice_$voiceId';
    // Ogg Vorbis works on Linux (gst-plugins-base). WAV works on Windows
    // (Media Foundation) and macOS (AVFoundation). Use the right one per
    // platform so previews work everywhere without extra codecs.
    if (Platform.isWindows || Platform.isMacOS) {
      return 'assets/voice_previews/$name.wav';
    }
    return 'assets/voice_previews/$name.ogg';
  }

  /// The bytes a [ByteData] from [rootBundle] actually represents.
  ///
  /// `rootBundle.load` returns a **view** into a larger buffer, and in a release
  /// build that buffer is shared. `buffer.asUint8List()` with no offset hands
  /// over the entire underlying buffer — so the WAV header is no longer at byte
  /// 0 and the decoder plays silence. Both the offset and the length matter.
  static Uint8List bytesOf(ByteData data) =>
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

  /// Plays [voiceId], or stops it if it is already the one playing.
  Future<void> toggle(int voiceId) async {
    lastError = null;
    if (_playing == voiceId) {
      await stop();
      return;
    }
    await stop();
    try {
      final file = await _materialise(voiceId);
      await _player.play(DeviceFileSource(file.path));
      _playing = voiceId;
      DebugLog.log('TTS-PREVIEW', 'sid=$voiceId ${p.basename(file.path)}');
    } catch (e) {
      // A failed tap used to be an unhandled async error: no sound, no icon
      // change, nothing in the UI. Surface it instead.
      lastError = '$e';
      DebugLog.log('TTS-PREVIEW', 'sid=$voiceId FAILED: $e');
    }
  }

  /// Copies the asset into a temp file with a real extension, once per voice.
  Future<File> _materialise(int voiceId) async {
    final cached = _files[voiceId];
    if (cached != null && cached.existsSync()) return cached;
    final dir = await getTemporaryDirectory();
    final name = voiceById(voiceId)?.name.toLowerCase() ?? 'voice_$voiceId';
    final ext = (Platform.isWindows || Platform.isMacOS) ? 'wav' : 'ogg';
    final file = File(p.join(dir.path, 'kotoba_preview_$name.$ext'));
    final data = await rootBundle.load(assetFor(voiceId));
    final bytes = bytesOf(data);
    if (bytes.isEmpty) {
      throw StateError('${assetFor(voiceId)} loaded but was empty');
    }
    final header = String.fromCharCodes(bytes.sublist(0, 4));
    final isOgg = header == 'OggS';
    final isWav = header == 'RIFF';
    if (bytes.length < 4 || (!isOgg && !isWav)) {
      // Guards the ByteData-view bug: a clip whose header is not at byte 0 is
      // exactly the file that fails to play.
      throw StateError('${assetFor(voiceId)} is not an Ogg stream');
    }
    await file.writeAsBytes(bytes, flush: true);
    _files[voiceId] = file;
    return file;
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
    for (final f in _files.values) {
      try {
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
    _files.clear();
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
