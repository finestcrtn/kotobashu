// Android speech recognition: whisper.cpp as a native library.
//
// The desktop engine runs `whisper-cli` as a subprocess. Android cannot
// execute bundled binaries and has no ffmpeg, so this engine loads the SAME
// pinned GGML Whisper model and Silero VAD file through the native
// whisper_cpp_flutter_plus bindings. No new model downloads are needed.
//
// Language routing is acoustic and PAIR-AWARE, exactly like the TTS labeler:
// VAD splits the utterance into chunks; whisper.cpp's own language detector
// scores each chunk with ONE encoder pass; we keep only the two languages the
// user selected (native + target) and force the better one for that chunk.
// No fastText-on-audio and no second language model.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

import '../debug/debug_log.dart';
import 'stt_result.dart';
import 'stt_service.dart';

// Build-time tuning knobs. Rebuild with e.g.
//   flutter build apk --release --split-per-abi \
//     --dart-define=KOTOBA_STT_BEAM=5 --dart-define=KOTOBA_STT_TEMP=0.1
// to try a different accuracy/speed balance without touching source.
const int kSttBeamSize =
    int.fromEnvironment('KOTOBA_STT_BEAM', defaultValue: 3);
// Dart has no double.fromEnvironment; pass temp in hundredths (0, 1, 2...).
const double kSttTemperature =
    int.fromEnvironment('KOTOBA_STT_TEMP', defaultValue: 0) / 100.0;
const int kSttThreads =
    int.fromEnvironment('KOTOBA_STT_THREADS', defaultValue: 4);

class AndroidWhisperEngine implements SttEngine {
  AndroidWhisperEngine({
    required this.modelPath,
    required this.native,
    required this.target,
    this.vadModelPath,
    this.threads = 4,
  });

  final String modelPath;
  final String native;
  final String target;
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

    // The cascade explicitly forces a language; skip routing in that case.
    if (language != null) {
      final r = await _transcribe(engine, pcm16k, language);
      return r ?? const RawTranscript(text: '');
    }

    final splitWatch = Stopwatch()..start();
    final chunks = await _chunks(pcm16k);
    splitWatch.stop();
    DebugLog.log('STT-TIME',
        'VAD split=${splitWatch.elapsedMilliseconds}ms chunks=${chunks.length} '
        'lengths=${chunks.map((c) => c.length ~/ 16).join(',')}s');
    final buffer = StringBuffer();
    String detected = native;
    for (var i = 0; i < chunks.length; i++) {
      final chunk = chunks[i];
      if (chunk.isEmpty) continue;
      final lidWatch = Stopwatch()..start();
      final lang = await _pickLanguage(engine, chunk);
      lidWatch.stop();
      final decWatch = Stopwatch()..start();
      final r = await _transcribe(engine, chunk, lang);
      decWatch.stop();
      DebugLog.log('STT-TIME',
          'chunk#$i ${chunk.length ~/ 16}s LID=${lidWatch.elapsedMilliseconds}ms '
          'decode=${decWatch.elapsedMilliseconds}ms');
      detected = lang;
      final text = r?.text.trim() ?? '';
      if (text.isNotEmpty) {
        if (buffer.isNotEmpty) buffer.write(' ');
        buffer.write(text);
      }
    }
    return RawTranscript(text: buffer.toString().trim(), lang: detected);
  }

  /// Splits on VAD speech segments when the model is available, otherwise
  /// decodes the whole recording as one chunk.
  Future<List<Float32List>> _chunks(Float32List pcm16k) async {
    final path = vadModelPath;
    if (path == null || !File(path).existsSync()) return [pcm16k];
    WhisperVad? vad;
    try {
      vad = WhisperVad.load(path);
      final segments = vad.segments(pcm16k);
      if (segments.isEmpty) return [pcm16k];
      // whisper.cpp reports VAD offsets in centiseconds, but the plugin's
      // VadSegment wraps them as Duration(milliseconds: t0 * 1000) — i.e. its
      // Duration is 100x too large. Convert back to 16 kHz sample indices:
      // seconds = ms / 100000, samples = seconds * 16000 = ms * 16 / 100.
      int sampleIndex(Duration d) => (d.inMilliseconds * 16) ~/ 100;
      final parts = [
        for (final s in segments)
          Float32List.sublistView(
            pcm16k,
            sampleIndex(s.start).clamp(0, pcm16k.length),
            sampleIndex(s.end).clamp(0, pcm16k.length),
          ),
      ];
      // Tiny VAD blips (<0.6 s) are mostly noise: LID accuracy collapses and
      // Whisper enters its temperature-fallback loop on them. Fold them into
      // the previous speech chunk instead.
      final merged = <Float32List>[];
      for (final part in parts) {
        if (part.isEmpty) continue;
        if (part.length < 9600 && merged.isNotEmpty) {
          final prev = merged.removeLast();
          final combined = Float32List(prev.length + part.length);
          combined.setAll(0, prev);
          combined.setRange(prev.length, combined.length, part);
          merged.add(combined);
        } else {
          merged.add(part);
        }
      }
      return merged.isEmpty ? [pcm16k] : merged;
    } catch (e) {
      DebugLog.log('STT-ANDROID', 'VAD split failed ($e); using whole clip');
      return [pcm16k];
    } finally {
      vad?.dispose();
    }
  }

  /// whisper.cpp pads to a 1500-frame (30 s) audio context unless told
  /// otherwise. A 1.3 s clip only needs ~130 mel frames (100 per second).
  /// Keeping the context short is the single biggest speed win.
  static int _audioContext(Float32List chunk) {
    final frames = (chunk.length / 160).ceil() + 16;
    return frames < 160 ? 160 : (frames / 32).ceil() * 32;
  }

  /// Whisper's own acoustic language probabilities, masked to the active
  /// pair. A language outside the pair can never win.
  Future<String> _pickLanguage(WhisperEngine engine, Float32List chunk) async {
    try {
      final probs = await engine.languageProbs(chunk,
          threads: kSttThreads, audioContext: _audioContext(chunk));
      final n = probs[native] ?? 0.0;
      final t = probs[target] ?? 0.0;
      final picked = t > n ? target : native;
      DebugLog.log('STT-ANDROID',
          'LID chunk: $native=${n.toStringAsFixed(3)} '
          '$target=${t.toStringAsFixed(3)} -> $picked');
      return picked;
    } catch (e) {
      DebugLog.log('STT-ANDROID', 'LID failed ($e); using $native');
      return native;
    }
  }

  Future<RawTranscript?> _transcribe(
      WhisperEngine engine, Float32List pcm16k, String language,
      {bool detectLanguage = false}) async {
    try {
      final result = await engine
          .transcribe(
            pcm16k,
            options: TranscribeOptions(
              language: language,
              detectLanguage: detectLanguage,
              threads: kSttThreads,
              // Beam search + temperature tuning are configurable at build time
              // via KOTOBA_STT_BEAM / KOTOBA_STT_TEMP dart-defines.
              strategy: WhisperSamplingStrategy.beamSearch,
              beamSize: kSttBeamSize,
              temperature: kSttTemperature,
              // Never loop through whisper's temperature fallbacks: on a
              // noisy short chunk that repeats the full decode up to 6 times.
              temperatureIncrement: 0,
              tokenTimestamps: false,
              maxTextContext: 512,
              audioContext: _audioContext(pcm16k),
            ),
          )
          .result;
      final text = result.text.trim();
      DebugLog.log('STT-ANDROID',
          'forced-$language -> chars=${text.length} '
          '${text.substring(0, text.length.clamp(0, 60))}');
      return RawTranscript(text: text, lang: result.language);
    } catch (e) {
      DebugLog.log('STT-ANDROID', 'forced-$language failed: $e');
      return null;
    }
  }
}
