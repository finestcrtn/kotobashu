// Android speech recognition: whisper.cpp as a native library.
//
// The desktop engine runs `whisper-cli` as a subprocess. Android cannot
// execute bundled binaries and has no ffmpeg, so this engine loads the SAME
// pinned GGML Whisper model and Silero VAD file through the native
// whisper_cpp_flutter_plus bindings instead. No new model downloads and no
// changes to the recording/PCM pipeline are needed.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

import '../debug/debug_log.dart';
import 'stt_result.dart';
import 'stt_service.dart';

class AndroidWhisperEngine implements SttEngine {
  AndroidWhisperEngine({
    required this.modelPath,
    this.vadModelPath,
    this.threads = 4,
  });

  final String modelPath;
  final String? vadModelPath;
  final int threads;

  WhisperEngine? _engine;

  @override
  bool get isLoaded => _engine != null;

  @override
  Future<void> load() async {
    if (_engine != null) return;
    if (!File(modelPath).existsSync()) {
      throw StateError('Whisper model not found: $modelPath');
    }
    try {
      _engine = await WhisperEngine.load(modelPath);
      DebugLog.log('STT-ANDROID', 'whisper.cpp engine loaded');
    } catch (e) {
      DebugLog.log('STT-ANDROID', 'engine load FAILED: $e');
      rethrow;
    }
  }

  @override
  Future<void> unload() async {
    _engine?.dispose();
    _engine = null;
  }

  @override
  Future<RawTranscript> decode(Float32List pcm16k, {String? language}) async {
    if (pcm16k.isEmpty) return const RawTranscript(text: '');
    final engine = _engine ?? await (load().then((_) => _engine));
    if (engine == null) return const RawTranscript(text: '');

    // VAD is used only for the auto pass, mirroring the desktop engine's
    // "forced decode skips VAD" behaviour in the language cascade.
    final forced = language != null;
    final result = await engine
        .transcribe(
          pcm16k,
          options: TranscribeOptions(
            language: language ?? 'auto',
            detectLanguage: !forced,
            threads: threads,
            enableVad: !forced && vadModelPath != null,
            vadModelPath: forced ? null : vadModelPath,
          ),
        )
        .result;
    DebugLog.log('STT-ANDROID',
        'decoded lang=${result.language} chars=${result.text.trim().length} '
        '${result.text.trim().substring(0, result.text.trim().length.clamp(0, 60))}');
    return RawTranscript(text: result.text.trim(), lang: result.language);
  }
}
