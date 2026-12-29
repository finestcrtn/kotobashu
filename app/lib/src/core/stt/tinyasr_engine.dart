// TinyASR engine behind the existing [SttEngine] interface.
//
// Replaces the Whisper stack on every platform: no `whisper-cli` subprocess,
// no `ffmpeg` cutting, no `whisper-vad-speech-segments`. The native runtime
// owns Silero VAD, tinylid and the active pair's 1–2 `.tzf` packs.
library;

import 'dart:async';
import 'dart:typed_data';

import '../debug/debug_log.dart';
import 'stt_result.dart';
import 'stt_service.dart';
import 'tinyasr_worker.dart';

class TinyAsrEngine implements SttEngine {
  TinyAsrEngine({
    required this.libraryPath,
    required this.modelsDir,
    required String native,
    required String target,
    this.threads = 2,
  })  : _native = native,
        _target = target;

  final String libraryPath;
  final String modelsDir;
  final int threads;

  String _native;
  String _target;
  Map<String, double> _lastScores = const {};
  TinyAsrWorker? _worker;
  bool _loaded = false;

  @override
  bool get isLoaded => _loaded;

  @override
  Map<String, double> get lastLanguageScores => _lastScores;

  @override
  Future<void> load() async {
    if (_loaded) return;
    final w = _worker ??= TinyAsrWorker();
    await w.start(
      libraryPath: libraryPath,
      modelsDir: modelsDir,
      threads: threads,
      native: _native,
      target: _target,
    );
    await w.load();
    _loaded = true;
    DebugLog.log('STT-TINYASR', 'loaded pair=$_native/$_target lib=$libraryPath');
  }

  /// Packs stay resident between turns for the active pair only (max 2).
  /// Unloading happens immediately on pair switch and on [dispose].
  @override
  Future<void> unload() async {
    // Deliberately a no-op: SpeechService calls this after every turn, and
    // reloading 35–80 MB of packed weights per utterance would add latency.
  }

  /// Fully release native memory and the isolate.
  Future<void> dispose() async {
    final w = _worker;
    _worker = null;
    _loaded = false;
    await w?.dispose();
  }

  @override
  void updateLanguagePair({required String native, required String target}) {
    final n = native.toLowerCase();
    final t = target.toLowerCase();
    if (n == _native && t == _target) return;
    _native = n;
    _target = t;
    // Ordered message: packs are unloaded/loaded before any later decode.
    _worker?.updateLanguagePair(native: n, target: t);
    DebugLog.log('STT-TINYASR', 'pair updated: $n/$t');
  }

  @override
  Future<RawTranscript> decode(Float32List pcm16k, {String? language}) async {
    if (pcm16k.isEmpty) return const RawTranscript(text: '');
    try {
      if (!_loaded) await load();
      final sw = Stopwatch()..start();
      final r = await _worker!.decode(pcm16k, language: language);
      sw.stop();
      if (r.scores.isNotEmpty) _lastScores = r.scores;
      if (r.speechSec > 0 || r.text.isNotEmpty) {
        final scoreText = r.scores.isEmpty
            ? ''
            : ' ${r.scores.entries.map((e) => '${e.key}=${e.value.toStringAsFixed(3)}').join(' ')}';
        DebugLog.log(
          'STT-TINYASR',
          'lang=${r.lang} speech=${r.speechSec.toStringAsFixed(2)}s$scoreText '
              'margin=${r.margin.toStringAsFixed(3)} '
              'fallback=${r.usedFallback} retry=${r.usedSessionRetry} '
              'chunks=${r.chunks.length} '
              '${sw.elapsedMilliseconds}ms «${_truncate(r.text)}»',
        );
        for (final c in r.chunks) {
          final cs = c.scores.entries
              .map((e) => '${e.key}=${e.value.toStringAsFixed(3)}')
              .join(' ');
          DebugLog.log(
            'STT-CHUNK',
            '[${c.startSec.toStringAsFixed(2)}-${c.endSec.toStringAsFixed(2)}s] '
                '${c.lang} $cs margin=${c.margin.toStringAsFixed(3)} '
                'conf=${c.confident} fb=${c.usedFallback} '
                'retry=${c.usedSessionRetry} «${_truncate(c.text, max: 80)}»',
          );
        }
      }
      return RawTranscript(text: r.text, lang: r.lang);
    } catch (e) {
      DebugLog.log('STT-TINYASR', 'decode failed: $e');
      return const RawTranscript(text: '');
    }
  }

  static String _truncate(String s, {int max = 120}) =>
      s.length <= max ? s : '${s.substring(0, max)}…';
}
