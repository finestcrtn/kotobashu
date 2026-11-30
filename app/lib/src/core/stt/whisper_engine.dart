import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../debug/debug_log.dart';
import 'stt_result.dart';
import 'desktop_lid.dart';
import 'stt_service.dart';
import 'stt_tuning.dart';

/// SttEngine implementation that runs `whisper-cli` as a subprocess.
///
/// The primary STT engine — standalone whisper.cpp subprocess with optional
/// Silero VAD segmentation before decode.
class WhisperEngine implements SttEngine {
  WhisperEngine({
    required this.binary,
    required this.model,
    required this.vadBinary,
    required this.sileroModel,
    this.silenceMinMs = 200,
    this.threads = kSttThreads,
    this.native,
    this.target,
  });

  final String binary;
  final String model;
  final String vadBinary;
  final String sileroModel;
  final int silenceMinMs;
  final int threads;

  /// The two languages of the active pair. Whisper's auto detection scores
  /// all 99 languages; a result outside the pair is re-decoded with the pair's
  /// native language so only the languages the learner actually uses win.
  String? native;
  String? target;
  Map<String, double> _lastScores = const {};
  DesktopLanguageScorer? _scorer;

  @override
  Map<String, double> get lastLanguageScores => _lastScores;

  @override
  void updateLanguagePair({required String native, required String target}) {
    DebugLog.log('STT-PAIR', 'engine pair updated: $native/$target (was $this.native/$this.target)');
    this.native = native;
    this.target = target;
  }

  // Development overrides. These are paths on the machine that built the app
  // and were hardcoded, which is the single reason STT could not run anywhere
  // else. Production resolution is Phase 26g: `SttModelLocator` finds the
  // downloaded artifacts, and these remain only so the dev loop and the STT
  // harness can point at a build without a rebuild.
  static const String? envBinary = String.fromEnvironment('KOTOBA_WHISPER_BIN');
  static const String? envModel = String.fromEnvironment('KOTOBA_WHISPER_MODEL');
  static const String? envVad = String.fromEnvironment('KOTOBA_WHISPER_VAD');
  static const String? envSilero = String.fromEnvironment('KOTOBA_WHISPER_SILERO');

  @override
  bool get isLoaded => true; // Subprocess per call — no persistent state.

  @override
  Future<void> load() async {}

  @override
  Future<void> unload() async {}

  @override
  @override
  Future<RawTranscript> decode(Float32List pcm16k, {String? language}) async {
    if (language != null) return decodeForced(pcm16k, language);
    if (pcm16k.isEmpty) return const RawTranscript(text: '');
    if (!File(binary).existsSync() || !File(model).existsSync()) {
      throw StateError('whisper-cli or model not found');
    }

    // Write PCM to temp 16kHz WAV.
    final dir = await Directory.systemTemp.createTemp('kotoba_stt_wav');
    final wav = File('${dir.path}/in.wav');
    _writeWav(wav, pcm16k, 16000);

    try {
      return await _transcribeWav(wav);
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Decode with forced language (no VAD split, direct whisper call).
  /// Used by the cascade when script check detects wrong language.
  Future<RawTranscript> decodeForced(Float32List pcm16k, String language) async {
    if (pcm16k.isEmpty) return const RawTranscript(text: '');
    if (!File(binary).existsSync() || !File(model).existsSync()) {
      throw StateError('whisper-cli or model not found');
    }

    final dir = await Directory.systemTemp.createTemp('kotoba_stt_forced');
    final wav = File('${dir.path}/in.wav');
    _writeWav(wav, pcm16k, 16000);

    try {
      final r = await Process.run(binary, [
        '-m', model, '-f', wav.path,
        '-l', language, '-nt', '-t', threads.toString(),
        '-ac', sttAudioContext(pcm16k.length).toString(),
        '-bs', kSttBeamSize.toString(), '-bo', '5',
        '-tp', kSttTemperature.toString(), '-nf',
      ], stdoutEncoding: utf8, stderrEncoding: utf8,
        environment: Platform.isMacOS
            ? {...Platform.environment, 'GGML_METAL_CONCURRENCY_DISABLE': '1'}
            : null);
      if (r.exitCode != 0) return const RawTranscript(text: '');
      return RawTranscript(text: (r.stdout as String).trim(), lang: language);
    } finally {
      try { await dir.delete(recursive: true); } catch (_) {}
    }
  }

  /// Transcribes a 16 kHz mono WAV: skips VAD for very short clips, otherwise
  /// splits into clauses and transcribes each with a fresh `-l auto`.
  Future<RawTranscript> _transcribeWav(File wav) async {
    final dir = await Directory.systemTemp.createTemp('kotoba_stt_wav_split');
    try {
      final durationSec = wav.lengthSync() / (16000 * 2);
      List<({int start, int end})> segments;
      if (durationSec < 3.0) {
        segments = [];
      } else {
        segments = await _splitSegments(wav);
      }

      if (segments.isEmpty) {
        final res = await _transcribeWholeClip(wav);
        return RawTranscript(text: res.text ?? '', lang: res.lang ?? 'auto');
      }

      final parts = <String>[];
       for (var i = 0; i < segments.length; i++) {
         final seg = File('${dir.path}/seg$i.wav');
         try {
           final cut = await Process.run('ffmpeg', [
             '-y', '-i', wav.path,
             '-ss', (segments[i].start / 1000).toStringAsFixed(3),
             '-to', (segments[i].end / 1000).toStringAsFixed(3),
             seg.path,
           ]);
           if (cut.exitCode != 0 || !seg.existsSync()) continue;
         } catch (_) {
           // ffmpeg unavailable (e.g. stock Windows): skip segmentation.
           continue;
         }
         final res = await _transcribeOnce(seg.path);
         final text = res.text;
         if (text != null && text.isNotEmpty) {
           parts.add(text);
         }
       }

      if (parts.isEmpty) {
        final res = await _transcribeWholeClip(wav);
        return RawTranscript(text: res.text ?? '', lang: res.lang ?? 'auto');
      }

      return RawTranscript(text: parts.join(' '), lang: 'auto');
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<({String? text, String? lang})> _transcribeWholeClip(File wav) =>
      _transcribeOnce(wav.path);

  Future<({String? text, String? lang})> _transcribeOnce(
    String wavPath, {
    String? language,
  }) async {
    // Exact Android approach: score the audio with whisper's own acoustic
    // detector, keep ONLY the two active pair languages, force the higher one,
    // then decode. No 99-language auto-detection wins by default.
    var chosen = language;
    if (chosen == null && native != null && target != null) {
      try {
        _scorer ??= await DesktopLanguageScorer.open(model: model);
        final scores = await _scorer!.scores(_wavPcm(File(wavPath)),
            threads: threads, audioContext: sttAudioContext(_wavPcm(File(wavPath)).length));
        final n = scores[native] ?? 0.0;
        final t = scores[target] ?? 0.0;
        _lastScores = {native!: n, target!: t};
        chosen = t > n ? target : native;
        DebugLog.log('STT-LID',
            'desktop LID: $native=${n.toStringAsFixed(3)} '
            '$target=${t.toStringAsFixed(3)} -> $chosen (${scores.length} langs)');
      } catch (e) {
        DebugLog.log('STT-LID', 'scorer unavailable ($e); using auto');
      }
    }
    var r = await _runWhisper(wavPath, noGpu: false, language: chosen);
    if (r.text == null) {
      r = await _runWhisper(wavPath, noGpu: true, language: chosen);
    }
    return r;
  }

  /// Reads a 16 kHz mono 16-bit WAV into normalized Float32 PCM.
  static Float32List _wavPcm(File file) {
    final bytes = file.readAsBytesSync();
    final n = bytes.length > 44 ? (bytes.length - 44) ~/ 2 : 0;
    final out = Float32List(n);
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(44 + i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  Future<({String? text, String? lang})> _runWhisper(
    String wavPath, {
    required bool noGpu,
    String? language,
  }) async {
    final args = [
      '-m', model,
      '-f', wavPath,
      '-l', language ?? 'auto',
      '-nt',
      '-t', threads.toString(),
      '-ac', sttAudioContext(_wavSamples(wavPath)).toString(),
      '-bs', kSttBeamSize.toString(),
      '-tp', kSttTemperature.toString(),
      '-nf',
    ];
    if (noGpu) args.add('-ng');
    DebugLog.log('STT-CMD', 'whisper-cli ${args.join(' ')}');
    final sw = Stopwatch()..start();
    try {
      final env = Map<String, String>.from(Platform.environment);
      if (Platform.isMacOS) {
        env['GGML_METAL_CONCURRENCY_DISABLE'] = '1';
      }
      final r = await Process.run(
        binary,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        environment: env,
      );
      sw.stop();
      DebugLog.log('STT-TIME', 'whisper ${sw.elapsedMilliseconds}ms exit=${r.exitCode}');
      if (r.exitCode != 0) return (text: null, lang: null);
      final raw = (r.stdout as String);
      DebugLog.log('STT-CMD', 'stdout len=${raw.length} stderr len=${(r.stderr as String).length}');
      DebugLog.log('STT-CMD', 'stdout=${raw.trim().substring(0, raw.trim().length.clamp(0,80))}');
      final text = raw.trim();
      final lang = language == null ? _detectedLang('${r.stderr}') : null;
      return (text: text.isEmpty ? null : text, lang: lang);
    } catch (_) {
      sw.stop();
      DebugLog.log('STT-TIME', 'whisper FAILED ${sw.elapsedMilliseconds}ms');
      return (text: null, lang: null);
    }
  }

  /// 16 kHz mono 16-bit WAV: (bytes - 44) / 2 samples.
  static int _wavSamples(String wavPath) {
    try {
      final len = File(wavPath).lengthSync();
      return len > 44 ? (len - 44) ~/ 2 : 0;
    } catch (_) {
      return 0;
    }
  }

  static String? _detectedLang(String log) {
    final m = RegExp(r'auto-detected language:\s*(\w+)').firstMatch(log);
    return m?.group(1);
  }

  Future<List<({int start, int end})>> _splitSegments(File wav) async {
    if (!File(vadBinary).existsSync() || !File(sileroModel).existsSync()) {
      return [];
    }
    try {
      final r = await Process.run(vadBinary, [
        '-vm', sileroModel,
        '-f', wav.path,
        '-vt', '0.5',
        '-vsd', silenceMinMs.toString(),
        '-vspd', '250',
        '-np',
      ], stdoutEncoding: utf8, stderrEncoding: utf8,
        environment: Platform.isMacOS
            ? {...Platform.environment, 'GGML_METAL_CONCURRENCY_DISABLE': '1'}
            : null);
      if (r.exitCode != 0) return [];

      final out = r.stdout as String;
      final raw = <({int start, int end})>[];
      for (final m in RegExp(
        r'Speech segment \d+: start = ([\d.]+), end = ([\d.]+)', multiLine: true,
      ).allMatches(out)) {
        final s = (double.parse(m.group(1)!) * 10).round();
        final e = (double.parse(m.group(2)!) * 10).round();
        if (e > s) raw.add((start: s, end: e));
      }
      if (raw.length <= 1) return [];

      return raw
          .map((seg) => (
                start: (seg.start - 100) < 0 ? 0 : seg.start - 100,
                end: seg.end + 100,
              ))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Writes PCM float32 data to a 16-bit mono WAV file.
  static void _writeWav(File file, Float32List pcm, int sampleRate) {
    final byteRate = sampleRate * 2;
    final dataSize = pcm.length * 2;
    final fileSize = 36 + dataSize;
    final header = ByteData(44);
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, fileSize, Endian.little);
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataSize, Endian.little);

    final bytes = Uint8List(44 + dataSize);
    bytes.setRange(0, 44, header.buffer.asUint8List());
    final bd = ByteData.sublistView(bytes);
    for (var i = 0; i < pcm.length; i++) {
      bd.setInt16(44 + i * 2, (pcm[i].clamp(-1.0, 1.0) * 32767).toInt(), Endian.little);
    }
    file.writeAsBytesSync(bytes);
  }
}
