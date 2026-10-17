import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';

// flutter test has no plugin loader, so locate the sherpa .so in the
// pub cache explicitly.
String? findNativeLibDir() {
  final home = Platform.environment['HOME'] ?? '/home/finestcrtn';
  final pkgs = Directory('$home/.pub-cache/hosted/pub.dev')
      .listSync()
      .whereType<Directory>()
      .where((d) => d.path.contains('sherpa_onnx_linux'))
      .toList()
    ..sort((a, b) => b.path.compareTo(a.path));
  for (final pkg in pkgs) {
    final lib = File('${pkg.path}/linux/x64/libsherpa-onnx-c-api.so');
    if (lib.existsSync()) return lib.parent.path;
  }
  return null;
}

Uint8List encodeWav(Float32List samples, int sampleRate) {
  final n = samples.length;
  final dataSize = n * 2;
  final fileSize = 36 + dataSize;
  final result = Uint8List(44 + dataSize);
  final bd = ByteData.sublistView(result);
  bd.setUint8(0, 0x52); bd.setUint8(1, 0x49);
  bd.setUint8(2, 0x46); bd.setUint8(3, 0x46);
  bd.setUint32(4, fileSize, Endian.little);
  bd.setUint8(8, 0x57); bd.setUint8(9, 0x41);
  bd.setUint8(10, 0x56); bd.setUint8(11, 0x45);
  bd.setUint8(12, 0x66); bd.setUint8(13, 0x6D);
  bd.setUint8(14, 0x74); bd.setUint8(15, 0x20);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  bd.setUint8(36, 0x64); bd.setUint8(37, 0x61);
  bd.setUint8(38, 0x74); bd.setUint8(39, 0x61);
  bd.setUint32(40, dataSize, Endian.little);
  for (var i = 0; i < n; i++) {
    bd.setInt16(44 + i * 2, (samples[i] * 32767).round().clamp(-32768, 32767), Endian.little);
  }
  return result;
}

const _whisperBinary =
    '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-cli';
const _vadBinary =
    '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/build/bin/whisper-vad-speech-segments';
const _sileroModel =
    '/home/finestcrtn/.local/share/kotoba-models/ggml-silero-v6.2.0.bin';
const _whisperModel =
    '/home/finestcrtn/.local/share/kotoba-models/ggml-large-v3-turbo-q5_0.bin';
const _jfkWav =
    '/home/finestcrtn/.local/share/kotoba-llama/whisper.cpp/samples/jfk.wav';

bool _envOk() =>
    File(_whisperBinary).existsSync() &&
    File(_vadBinary).existsSync() &&
    File(_whisperModel).existsSync() &&
    File(_sileroModel).existsSync() &&
    findNativeLibDir() != null;

Future<String> _whisper(String wav) async {
  final w = await Process.run(_whisperBinary, [
    '-m', _whisperModel, '-f', wav, '-l', 'auto', '-nt', '-np',
  ]);
  if (w.exitCode != 0) return '';
  return (w.stdout as String).trim();
}

bool _hasCyrillic(String s) => s.runes.any((r) => r >= 0x400 && r <= 0x4FF);
bool _hasJapanese(String s) =>
    s.runes.any((r) => (r >= 0x3040 && r <= 0x30FF) || (r >= 0x4E00 && r <= 0x9FFF));

/// Splits a wav into clauses with Silero VAD (centisecond output -> ms),
/// transcribing each clause with its own fresh `-l auto` (mirrors
/// SpeechService.transcribe).
Future<String> _segmentedTranscribe(
  OfflineTts tts,
  String a,
  String b,
  double gapSec,
  int splitMs,
  String dir,
  String tag,
) async {
  final sa = tts.generateWithConfig(
    text: a, config: const OfflineTtsGenerationConfig(sid: 0, speed: 1.0, numSteps: 8),
  ).samples;
  final sb = tts.generateWithConfig(
    text: b, config: const OfflineTtsGenerationConfig(sid: 0, speed: 1.0, numSteps: 8),
  ).samples;
  File('$dir/${tag}a.wav').writeAsBytesSync(encodeWav(sa, 44100));
  File('$dir/${tag}b.wav').writeAsBytesSync(encodeWav(sb, 44100));
  await Process.run('ffmpeg', [
    '-f', 'lavfi', '-i', 'anullsrc=r=16000:cl=mono', '-t', gapSec.toString(), '-y',
    '$dir/${tag}sil.wav',
  ]);
  final mixed = '$dir/${tag}m.wav';
  final cc = await Process.run('ffmpeg', [
    '-y', '-i', '$dir/${tag}a.wav', '-i', '$dir/${tag}sil.wav', '-i', '$dir/${tag}b.wav',
    '-filter_complex',
    '[0:a]aresample=16000,aformat=channel_layouts=mono[a];[2:a]aresample=16000,aformat=channel_layouts=mono[c];[a][1:a][c]concat=n=3:v=0:a=1',
    mixed,
  ]);
  if (cc.exitCode != 0) return '';

  final v = await Process.run(_vadBinary, [
    '-vm', _sileroModel, '-f', mixed, '-vt', '0.5', '-vsd', splitMs.toString(),
    '-vspd', '250', '-np',
  ], stdoutEncoding: utf8);
  if (v.exitCode != 0) return _whisper(mixed);
  final out = v.stdout as String;
  final segs = <(int, int)>[];
  for (final m in RegExp(r'Speech segment \d+: start = ([\d.]+), end = ([\d.]+)',
      multiLine: true).allMatches(out)) {
    final s = (double.parse(m.group(1)!) * 10).round(); // centiseconds -> ms
    final e = (double.parse(m.group(2)!) * 10).round();
    if (e > s) segs.add((s, e));
  }
  if (segs.length <= 1) return _whisper(mixed);

  final parts = <String>[];
  for (var i = 0; i < segs.length; i++) {
    final seg = '$dir/${tag}s$i.wav';
    final cut = await Process.run('ffmpeg', [
      '-y', '-i', mixed,
      '-ss', (segs[i].$1 / 1000 - 0.05).toStringAsFixed(3),
      '-to', (segs[i].$2 / 1000 + 0.05).toStringAsFixed(3),
      seg,
    ]);
    if (cut.exitCode != 0) continue;
    final t = await _whisper(seg);
    if (t.isNotEmpty) parts.add(t);
  }
  if (parts.isEmpty) return _whisper(mixed);
  return parts.join(' ');
}

void main() {
  late String root;
  late String ttsDir;

  setUpAll(() {
    root = Directory.current.path;
    // Where the Supertonic files are NOW. They used to be bundled under
    // `assets/models/supertonic` and were extracted from there, so this test
    // pointed at the bundle. It hard-failed with "supertonic dir must exist"
    // the moment the weights were unbundled -- a live test that fails because it
    // cannot find a model is a live test reporting the wrong thing, since every
    // other test in this file skips when a model is absent.
    final candidates = [
      '${Platform.environment['HOME']}'
          '/.local/share/com.kotoba.kotoba/models/tts',
      '$root/assets/models/supertonic',
    ];
    ttsDir = candidates.firstWhere(
        (d) => Directory(d).existsSync() &&
            File('$d/duration_predictor.int8.onnx').existsSync(),
        orElse: () => candidates.last);
    if (!Directory(ttsDir).existsSync() ||
        !File('$ttsDir/duration_predictor.int8.onnx').existsSync()) {
      markTestSkipped('supertonic models not present (run tts_pin_check.dart)');
    }
  });

  test('whisper-cli transcribes English audio (multilingual V3 Turbo)', () async {
    if (!File(_whisperBinary).existsSync() || !File(_whisperModel).existsSync()) {
      markTestSkipped('whisper-cli or model not present');
      return;
    }
    expect(File(_jfkWav).existsSync(), isTrue);
    final text = await _whisper(_jfkWav);
    expect(text, isNotEmpty, reason: 'whisper should transcribe the sample');
  });

  test('Silero VAD + per-clause whisper transcribes mixed RU/EN, RU/JP, EN/JP',
      () async {
    if (!_envOk()) {
      markTestSkipped('whisper-cli/vad/model or sherpa not present');
      return;
    }
    initBindings(findNativeLibDir());
    final tts = OfflineTts(
      OfflineTtsConfig(
        model: OfflineTtsModelConfig(
          supertonic: OfflineTtsSupertonicModelConfig(
            durationPredictor: '$ttsDir/duration_predictor.int8.onnx',
            textEncoder: '$ttsDir/text_encoder.int8.onnx',
            vectorEstimator: '$ttsDir/vector_estimator.int8.onnx',
            vocoder: '$ttsDir/vocoder.int8.onnx',
            ttsJson: '$ttsDir/tts.json',
            unicodeIndexer: '$ttsDir/unicode_indexer.bin',
            voiceStyle: '$ttsDir/voice.bin',
          ),
          numThreads: 2,
        ),
      ),
    );
    final tmp = Directory.systemTemp.createTempSync('kotoba_multi');
    try {
      const splitMs = 500;

      final ruen = await _segmentedTranscribe(
          tts, 'привет. как дела?', 'hello there, how are you?',
          0.5, splitMs, tmp.path, 'ruen');
      // ignore: avoid_print
      print('RU/EN -> $ruen');
      expect(ruen.toLowerCase(), contains('hello'),
          reason: 'EN missing: $ruen');
      expect(_hasCyrillic(ruen), isTrue, reason: 'RU missing: $ruen');

      final rujp = await _segmentedTranscribe(
          tts, 'Привет, как дела?', 'こんにちは、お元気ですか？',
          0.5, splitMs, tmp.path, 'rujp');
      // ignore: avoid_print
      print('RU/JP -> $rujp');
      expect(_hasCyrillic(rujp), isTrue, reason: 'RU missing in RU/JP: $rujp');
      expect(_hasJapanese(rujp), isTrue,
          reason: 'JP missing in RU/JP: $rujp');

      final enjp = await _segmentedTranscribe(
          tts, 'Hello, how are you?', 'こんにちは、お元気ですか？',
          0.5, splitMs, tmp.path, 'enjp');
      // ignore: avoid_print
      print('EN/JP -> $enjp');
      expect(enjp.toLowerCase(), contains('hello'),
          reason: 'EN missing in EN/JP: $enjp');
      expect(_hasJapanese(enjp), isTrue,
          reason: 'JP missing in EN/JP: $enjp');
    } finally {
      tts.free();
      tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('TTS synthesizes Japanese speech to a playable wav (multilingual)', () {
    if (!File('$ttsDir/duration_predictor.int8.onnx').existsSync()) {
      markTestSkipped('supertonic models not present (run tts_pin_check.dart)');
      return;
    }
    final libDir = findNativeLibDir();
    expect(libDir, isNotNull, reason: 'sherpa_onnx_linux .so not found');
    initBindings(libDir);

    final tts = OfflineTts(
      OfflineTtsConfig(
        model: OfflineTtsModelConfig(
          supertonic: OfflineTtsSupertonicModelConfig(
            durationPredictor: '$ttsDir/duration_predictor.int8.onnx',
            textEncoder: '$ttsDir/text_encoder.int8.onnx',
            vectorEstimator: '$ttsDir/vector_estimator.int8.onnx',
            vocoder: '$ttsDir/vocoder.int8.onnx',
            ttsJson: '$ttsDir/tts.json',
            unicodeIndexer: '$ttsDir/unicode_indexer.bin',
            voiceStyle: '$ttsDir/voice.bin',
          ),
          numThreads: 2,
        ),
      ),
    );

    final audio = tts.generateWithConfig(
      text: 'こんにちは。元気ですか？',
      config: const OfflineTtsGenerationConfig(sid: 0, speed: 1.0, numSteps: 8),
    );

    expect(audio.sampleRate, greaterThan(0));
    expect(audio.samples.length, greaterThan(0),
        reason: 'supertonic should synthesize Japanese audio');

    final out = File('/tmp/kotoba_tts_smoke.wav');
    out.writeAsBytesSync(encodeWav(audio.samples, audio.sampleRate));

    tts.free();
    expect(out.lengthSync(), greaterThan(44),
        reason: 'wav file should be written');
  });
}
