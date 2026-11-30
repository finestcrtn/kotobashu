// Writes Edge TTS audio to a file the platform's audio player can decode.
//
// Edge returns CBR MP3. Local speech deliberately encodes to OGG Vorbis,
// because audioplayers on Linux goes through GStreamer playbin and many Linux
// installs ship MP3 *decoders* but no MP3 *demuxer*: a valid .mp3 then fails
// with "Internal data stream error" at typefind. Transcoding to OGG with the
// ffmpeg the app already uses for local speech makes online voices playable on
// those same machines. macOS/Windows players handle MP3 natively, so they keep
// the original bytes.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../debug/debug_log.dart';

/// Writes [mp3] to a uniquely named temp file and returns its path.
///
/// [name] must be unique per playback (no shared filename): a previous reply
/// may still have the old file open while a new one is synthesized.
Future<String> writeEdgeAudioForPlayback(Uint8List mp3,
    {required String name}) async {
  final dir = await getTemporaryDirectory();

  if (Platform.isLinux) {
    final oggPath = p.join(dir.path, '$name.ogg');
    try {
      final process = await Process.start('ffmpeg', [
        '-y',
        '-v', 'error',
        '-f', 'mp3',
        '-i', 'pipe:0',
        '-c:a', 'libvorbis',
        '-q:a', '4',
        oggPath,
      ]);
      process.stdin.add(mp3);
      await process.stdin.close();
      final exitCode = await process.exitCode;
      final ogg = File(oggPath);
      if (exitCode == 0 && ogg.existsSync() && ogg.lengthSync() > 0) {
        return oggPath;
      }
      DebugLog.log('TTS-EDGE',
          'OGG transcode failed (exit=$exitCode) for $name; using MP3');
      if (ogg.existsSync()) {
        try {
          ogg.deleteSync();
        } catch (_) {}
      }
    } catch (e) {
      DebugLog.log('TTS-EDGE',
          'ffmpeg unavailable ($e) for $name; using MP3');
    }
  }

  final mp3Path = p.join(dir.path, '$name.mp3');
  await File(mp3Path).writeAsBytes(mp3);
  return mp3Path;
}
