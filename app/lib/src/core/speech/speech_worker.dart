import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'pcm_silence_trimmer.dart';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import '../debug/debug_log.dart';
import 'wav.dart';

/// Denoising steps are the most expensive loop in Supertonic.
///
/// Measured on this desktop (i7-1255U): 4 threads + 5 steps synthesized a
/// 47-char Russian sentence in 1274 ms vs 2541 ms with the old 8 threads +
/// 8 steps. The ARM-optimized pack's author also recommends at least 5 steps
/// (4 leaves audible high-frequency noise in Russian), so 5 is the safe floor
/// on both platforms.
const int defaultTtsNumSteps = 5;

/// Phone SoCs have 2-4 big cores; 8 threads makes them wait on efficiency
/// cores. On this hybrid desktop, 12 threads was slowest and 4 fastest —
/// Supertonic's stages are sequential and extra threads only pay off up to
/// the big-core count.
const int defaultTtsNumThreads = 4;

/// Result of a TTS synthesis performed inside the worker isolate:
/// the complete WAV bytes and the audio duration.
class SynthResult {
  final Uint8List wavData;
  final int durationMs;
  const SynthResult(this.wavData, this.durationMs);
}

/// Long-lived background isolate that owns the sherpa-onnx TTS model
/// (Supertonic 3, multilingual) so that heavy inference never blocks the UI.
///
/// sherpa-onnx requires its FFI bindings to be initialized in every
/// isolate that uses it, so all TTS work happens inside this isolate. STT is
/// handled separately by `whisper-cli` (a subprocess), not here.
class SpeechWorker {
  Isolate? _isolate;
  SendPort? _sendPort;
  final ReceivePort _receivePort = ReceivePort();
  final Map<int, Completer<dynamic>> _pending = {};
  int _nextId = 0;

  /// Controller for streaming TTS chunks from the background isolate.
  /// Emits `{'cmd': 'ttsChunk', ...}` and `{'cmd': 'ttsDone', ...}` maps.
  final StreamController<Map<String, dynamic>> _streamController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Stream of streaming TTS messages from the worker isolate.
  Stream<Map<String, dynamic>> get ttsStream => _streamController.stream;

  SpeechWorker();

  Future<void> start({required String modelDir}) async {
    final ready = Completer<SendPort>();
    _receivePort.listen((msg) {
      if (msg is SendPort) {
        if (!ready.isCompleted) ready.complete(msg);
      } else if (msg is Map && msg['cmd'] is String) {
        _onStreamMessage(msg);
      } else {
        _onResponse(msg);
      }
    });

    _isolate = await Isolate.spawn(_workerEntry, _receivePort.sendPort);
    final sendPort = await ready.future;
    _sendPort = sendPort;

    final ok = await _request<bool>({'cmd': 'init', 'modelDir': modelDir});
    if (ok != true) {
      throw StateError('SpeechWorker failed to initialize models');
    }
  }

  Future<SynthResult> synthesize(
    String text, {
    int sid = 0,
    int? numSteps,
    double? speed,
    String? lang,
  }) async {
    final res = await _request<Map<dynamic, dynamic>>({
      'cmd': 'synthesize',
      'text': text,
      'sid': sid,
      'numSteps': numSteps ?? defaultTtsNumSteps,
      if (speed != null) 'speed': speed,
      if (lang != null) 'lang': lang,
    });
    final wav = (res['wavData'] as Uint8List?) ?? Uint8List(0);
    final ms = (res['durationMs'] as int?) ?? 0;
    return SynthResult(wav, ms);
  }

  /// Starts streaming TTS synthesis. PCM chunks are sent back as they are
  /// generated via `{'cmd': 'ttsChunk', 'samples': Float32List, 'sampleRate': int}`
  /// messages, followed by `{'cmd': 'ttsDone', 'totalSamples': int}`.
  /// [id] is a session tag echoed in every message so the listener can
  /// ignore stale chunks from a previous cancelled session.
  void synthesizeStream(
    String text, {
    int sid = 0,
    int? numSteps,
    double? speed,
    int? id,
    int? index,
    String? lang,
  }) {
    final msgId = id ?? _nextId++;
    _sendPort!.send({
      'cmd': 'synthesizeStream',
      'text': text,
      'sid': sid,
      'numSteps': numSteps ?? defaultTtsNumSteps,
      if (speed != null) 'speed': speed,
      if (lang != null) 'lang': lang,
      'id': msgId,
      if (index != null) 'index': index,
    });
  }

  /// Sentence-by-sentence streaming synthesis. The text is split into
  /// sentences on the worker side. Each sentence is generated separately and
  /// sent back as it completes: `{'cmd': 'sentenceDone', 'index': i,
  /// 'text': sentence, 'totalSamples': int, 'sampleRate': int, 'samples':
  /// Float32List}`. After all sentences, `{'cmd': 'allSentencesDone'}` is sent.
  void synthesizeSentences(
    String text, {
    int sid = 0,
    int? numSteps,
    double? speed,
    String? lang,
  }) {
    final id = _nextId++;
    _sendPort!.send({
      'cmd': 'synthesizeSentences',
      'text': text,
      'sid': sid,
      'numSteps': numSteps ?? defaultTtsNumSteps,
      if (speed != null) 'speed': speed,
      if (lang != null) 'lang': lang,
      'id': id,
    });
  }

  /// Initializes a streaming Silero VAD in the worker for live speech-segment
  /// detection during recording. [minSilenceSec] is the gap (in seconds) that
  /// closes a detected speech segment.
  Future<void> initVad(String modelPath, double minSilenceSec) async {
    final ok = await _request<bool>({
      'cmd': 'initVad',
      'modelPath': modelPath,
      'minSilenceSec': minSilenceSec,
    });
    if (ok != true) throw StateError('Failed to initialize VAD');
  }

  /// Feeds raw PCM float samples to the live VAD. Detected speech segments are
  /// emitted to [ttsStream] as `{'cmd': 'vadSegment', 'samples': Float32List,
  /// 'start': int}` messages.
  void vadAccept(Float32List samples) {
    _sendPort!.send({'cmd': 'vadAccept', 'samples': samples});
  }

  /// Flushes the VAD (closes any open segment) and waits until all pending
  /// `vadSegment` messages have been emitted.
  Future<void> vadFlush() async {
    await _request<bool>({'cmd': 'vadFlush'});
  }

  /// Resets the VAD state (called between sessions).
  Future<void> vadReset() async {
    await _request<bool>({'cmd': 'vadReset'});
  }

  Future<void> stop() async {
    try {
      await _request<void>({'cmd': 'dispose'});
    } catch (_) {}
    _isolate?.kill(priority: Isolate.immediate);
    _receivePort.close();
    _sendPort = null;
  }

  Future<T> _request<T>(Map<String, dynamic> payload) {
    final id = _nextId++;
    payload['id'] = id;
    final completer = Completer<T>();
    _pending[id] = completer;
    _sendPort!.send(payload);
    return completer.future;
  }

  void _onStreamMessage(dynamic msg) {
    if (msg is Map) {
      _streamController.add(Map<String, dynamic>.from(msg));
    }
  }

  void _onResponse(dynamic msg) {
    if (msg is! Map) return;
    final id = msg['id'];
    final completer = _pending.remove(id);
    if (completer == null) return;
    if (msg.containsKey('error')) {
      completer.completeError(StateError('${msg['error']}'));
    } else {
      completer.complete(msg['result']);
    }
  }
}

/// Isolate entry point. Receives a [controlPort] (the main isolate's port)
/// and replies with its own SendPort first, then serves model requests.
Future<void> _workerEntry(SendPort controlPort) async {
  final receivePort = ReceivePort();
  controlPort.send(receivePort.sendPort);

  OfflineTts? tts;
  VoiceActivityDetector? vad;
  bool running = true;

  await for (final msg in receivePort) {
    if (running && msg is Map && msg['cmd'] is String) {
      final cmd = msg['cmd'] as String;
      final id = msg['id'];
      try {
        switch (cmd) {
          case 'initVad':
            vad?.free();
            final modelPath = msg['modelPath'] as String;
            final mss = (msg['minSilenceSec'] as num?)?.toDouble() ?? 0.5;
            DebugLog.log('STT-VAD', 'init model=$modelPath silence=$mss');
            vad = VoiceActivityDetector(
              config: VadModelConfig(
                sampleRate: 16000,
                numThreads: 2,
                provider: 'cpu',
                debug: false,
                sileroVad: SileroVadModelConfig(
                  model: modelPath,
                  threshold: 0.5,
                  minSilenceDuration: mss,
                  minSpeechDuration: 0.25,
                  windowSize: 512,
                  maxSpeechDuration: 8.0,
                ),
              ),
              bufferSizeInSeconds: 20,
            );
            DebugLog.log('STT-VAD', 'init ok');
            controlPort.send({'id': id, 'result': true});
            break;
          case 'vadAccept':
            final samples = msg['samples'] as Float32List?;
            DebugLog.log('STT-VAD', 'accept samples=${samples?.length ?? 0}');
            if (samples != null && samples.isNotEmpty) {
              vad?.acceptWaveform(samples);
              _drainVadSegments(controlPort, vad);
              DebugLog.log('STT-VAD', 'after-accept ok');
            }
            break;
          case 'vadFlush':
            try {
              vad?.flush();
              _drainVadSegments(controlPort, vad);
            } catch (e) {
              DebugLog.log('STT-VAD', 'flush error: $e');
            }
            DebugLog.log('STT-VAD', 'flush done');
            controlPort.send({'id': id, 'result': true});
            break;
          case 'vadReset':
            vad?.reset();
            controlPort.send({'id': id, 'result': true});
            break;
          case 'init':
            initBindings();
            final modelDir = msg['modelDir'] as String;
            tts = _buildTts(modelDir);
            controlPort.send({'id': id, 'result': true});
            break;
          case 'synthesize':
            final result = _runTts(
              tts,
              msg['text'] as String,
              msg['sid'] as int? ?? 0,
              (msg['numSteps'] as int?) ?? defaultTtsNumSteps,
              _speedOf(msg),
              msg['lang'] as String?,
            );
            controlPort.send({
              'id': id,
              'result': {
                'wavData': result.wavData,
                'durationMs': result.durationMs,
              },
            });
            break;
          case 'synthesizeStream':
            _runTtsStream(
              controlPort,
              tts,
              msg['text'] as String,
              msg['sid'] as int? ?? 0,
              (msg['numSteps'] as int?) ?? defaultTtsNumSteps,
              msg['id'] as int? ?? 0,
              _speedOf(msg),
              msg['index'] as int? ?? -1,
              msg['lang'] as String?,
            );
            break;
          case 'synthesizeSentences':
            _runTtsSentences(
              controlPort,
              tts,
              msg['text'] as String,
              msg['sid'] as int? ?? 0,
              (msg['numSteps'] as int?) ?? defaultTtsNumSteps,
              _speedOf(msg),
              msg['lang'] as String?,
            );
            break;
          case 'dispose':
            tts?.free();
            tts = null;
            controlPort.send({'id': id, 'result': null});
            running = false;
            break;
          default:
            controlPort.send({'id': id, 'error': 'Unknown cmd: $cmd'});
        }
      } catch (e) {
        controlPort.send({'id': id, 'error': '$e'});
      }
      if (!running) break;
    }
  }
}

/// Pops any completed speech segments from the live VAD and forwards them to
/// the main isolate as `vadSegment` messages.
void _drainVadSegments(SendPort controlPort, VoiceActivityDetector? vad) {
  if (vad == null) return;
  while (vad.isDetected()) {
    final seg = vad.front();
    vad.pop();
    controlPort.send({
      'cmd': 'vadSegment',
      'samples': seg.samples,
      'start': seg.start,
    });
  }
}

/// Reads an optional speaking rate off a worker message, defaulting to natural.
double _speedOf(Map<dynamic, dynamic> msg) {
  final raw = msg['speed'];
  if (raw is num) {
    final v = raw.toDouble();
    if (v > 0) return v;
  }
  return 1.0;
}

OfflineTts _buildTts(String dir) {
  // [dir] IS the Supertonic directory, not a parent of it. It used to append
  // 'supertonic' itself, which was only right while the files were extracted
  // from bundled assets into a subdirectory.
  return OfflineTts(
    OfflineTtsConfig(
      model: OfflineTtsModelConfig(
        supertonic: OfflineTtsSupertonicModelConfig(
          durationPredictor: p.join(dir, 'duration_predictor.int8.onnx'),
          textEncoder: p.join(dir, 'text_encoder.int8.onnx'),
          vectorEstimator: p.join(dir, 'vector_estimator.int8.onnx'),
          vocoder: p.join(dir, 'vocoder.int8.onnx'),
          ttsJson: p.join(dir, 'tts.json'),
          unicodeIndexer: p.join(dir, 'unicode_indexer.bin'),
          voiceStyle: p.join(dir, 'voice.bin'),
        ),
        numThreads: defaultTtsNumThreads,
      ),
    ),
  );
}

/// Runs Supertonic TTS and returns the WAV bytes plus duration in ms.
SynthResult _runTts(
  OfflineTts? tts,
  String text,
  int sid,
  int numSteps, [
  double speed = 1.0,
  String? lang,
]) {
  if (tts == null) throw StateError('TTS not initialized');
  if (text.trim().isEmpty) return SynthResult(Uint8List(0), 0);

  // The language is supplied per segment by TtsLanguageLabeler. Supertonic
  // reads it from `extra['lang']`; without it the model guesses, which is
  // exactly what produced the foreign accent on a correctly split segment.
  final audio = tts.generateWithConfig(
    text: text,
    config: OfflineTtsGenerationConfig(
      sid: sid,
      speed: speed,
      numSteps: numSteps,
      extra: generationExtra(lang),
    ),
  );
  if (audio.samples.isEmpty || audio.sampleRate == 0) {
    return SynthResult(Uint8List(0), 0);
  }

  final durationMs = (audio.samples.length * 1000 / audio.sampleRate).round();
  return SynthResult(encodeWav(audio.samples, audio.sampleRate), durationMs);
}

/// Deterministic, reliability-first Supertonic generation knobs.
const _generationExtra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

/// The per-request extras handed to Supertonic.
///
/// `lang` is the ISO-639-1 code chosen for THIS segment. It is the only way
/// the model is told which language it is rendering; without it, a German
/// sentence cut out of a Russian reply is read with a Russian accent.
Map<String, Object> generationExtra(String? lang) => {
  ..._generationExtra,
  if (lang != null && lang.isNotEmpty) 'lang': lang,
};

/// Runs streaming TTS via [generateWithCallback], sending PCM chunks back to
/// the main isolate as they are generated. The callback fires synchronously
/// on the isolate thread; SendPort.send is non-blocking so chunks queue up
/// and are processed by the main isolate as they arrive.
/// [streamId] is echoed in every message so the listener can ignore stale
/// chunks from a previous cancelled session.
void _runTtsStream(
  SendPort controlPort,
  OfflineTts? tts,
  String text,
  int sid,
  int numSteps,
  int streamId,
  double speed,
  int segmentIndex,
  String? lang,
) {
  if (tts == null || text.trim().isEmpty) {
    controlPort.send({
      'cmd': 'ttsDone',
      'totalSamples': 0,
      'sampleRate': 0,
      'streamId': streamId,
      'index': segmentIndex,
    });
    return;
  }

  // Edge-silence trimming happens HERE, not on the interface isolate.
  //
  // It is per-sample work, and it used to run in the ttsChunk handler on the
  // isolate that draws the app. That was a measured freeze, not a guess: the
  // model emits one chunk per synthesis, so a 60-second reply arrived as a
  // single 2.6-million-sample message and the trimming held the UI thread long
  // enough that the interface stopped responding and the first word of the reply
  // went missing with it (tool/trimmer_perf.dart).
  //
  // The worker already has the samples, already knows where a segment begins and
  // ends, and is already off the interface thread -- so the work belongs here.
  // What crosses the port is a finished Float32List, which is one memcpy, and
  // the interface thread goes back to doing nothing per sample.
  final reportedSampleRate = tts.sampleRate;
  final trimmer = PcmSilenceTrimmer(sampleRate: reportedSampleRate);
  var sentSamples = 0;

  void sendChunk(Float32List samples) {
    if (samples.isEmpty) return;
    sentSamples += samples.length;
    controlPort.send({
      'cmd': 'ttsChunk',
      'samples': samples,
      'streamId': streamId,
      'index': segmentIndex,
      if (sentSamples == samples.length) 'sampleRate': reportedSampleRate,
    });
  }

  tts.generateWithConfig(
    text: text,
    config: OfflineTtsGenerationConfig(
      sid: sid,
      speed: speed,
      numSteps: numSteps,
      extra: generationExtra(lang),
    ),
    onProgress: (Float32List samples, _) {
      if (samples.isEmpty) return 0;
      sendChunk(trimmer.add(samples));
      return 0;
    },
  );

  // The last of this segment's speech may still be in the trimmer's tail window.
  sendChunk(trimmer.finish());

  controlPort.send({
    'cmd': 'ttsDone',
    'totalSamples': sentSamples,
    'sampleRate': reportedSampleRate,
    'index': segmentIndex,
    'trimmedSamples': trimmer.trimmedSamples,
    // True when a leading run was too long to be framing silence, so padding was
    // kept rather than a word dropped. Surfaced by the interface so a clipped
    // reply is explainable from the log.
    'gaveUpOnLeadingTrim': trimmer.gaveUpOnLeadingTrim,
    'streamId': streamId,
  });
}

/// Splits text into sentences for per-sentence TTS streaming.
List<String> _splitSentences(String text) {
  // Match one or more sentence-ending characters followed by optional
  // whitespace. This preserves the delimiter with each sentence.
  final re = RegExp(r'([。！？.!?]+[\s]*)');
  final parts = text.split(re);

  final sentences = <String>[];
  for (var i = 0; i < parts.length; i += 2) {
    final sentence = parts[i];
    if (i + 1 < parts.length) {
      // Attach the delimiter (next part) back to the sentence.
      sentences.add(sentence + parts[i + 1]);
    } else {
      sentences.add(sentence);
    }
  }

  // Merge tiny fragments (e.g. empty strings or single punctuation).
  final merged = <String>[];
  for (final s in sentences) {
    if (s.trim().isEmpty) continue;
    if (merged.isNotEmpty && merged.last.trim().length < 3) {
      merged[merged.length - 1] = merged.last + s;
    } else {
      merged.add(s);
    }
  }
  return merged;
}

/// Generates one sentence at a time via [generateWithConfig] and sends the
/// result back per sentence. This gives the main isolate the ability to start
/// playing audio for sentence N while sentence N+1 is still generating.
void _runTtsSentences(
  SendPort controlPort,
  OfflineTts? tts,
  String text,
  int sid,
  int numSteps,
  double speed,
  String? lang,
) {
  if (tts == null || text.trim().isEmpty) {
    controlPort.send({'cmd': 'allSentencesDone'});
    return;
  }

  final sentences = _splitSentences(text);
  if (sentences.isEmpty) {
    controlPort.send({'cmd': 'allSentencesDone'});
    return;
  }

  for (var i = 0; i < sentences.length; i++) {
    final sentence = sentences[i];
    if (sentence.trim().isEmpty) continue;

    final audio = tts.generateWithConfig(
      text: sentence,
      config: OfflineTtsGenerationConfig(
        sid: sid,
        speed: speed,
        numSteps: numSteps,
        extra: generationExtra(lang),
      ),
    );

    if (audio.samples.isEmpty || audio.sampleRate == 0) continue;

    final pcmBytes = _floatToPcm16LE(audio.samples);
    controlPort.send({
      'cmd': 'sentenceDone',
      'index': i,
      'text': sentence,
      'samples': pcmBytes,
      'sampleRate': audio.sampleRate,
      'totalSamples': audio.samples.length,
    });
  }

  controlPort.send({'cmd': 'allSentencesDone'});
}

/// Converts Float32 audio samples to a PCM16 little-endian byte buffer.
Uint8List _floatToPcm16LE(Float32List samples) {
  final result = Uint8List(samples.length * 2);
  final bd = ByteData.sublistView(result);
  for (var i = 0; i < samples.length; i++) {
    final clamped = samples[i].clamp(-1.0, 1.0);
    final int16 = (clamped * 32767).toInt();
    bd.setInt16(i * 2, int16, Endian.little);
  }
  return result;
}
