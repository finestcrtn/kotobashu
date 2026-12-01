// Dev tool — generates local-TTS evaluation clips for STT tuning. Each
// segment is rendered with the same Supertonic knobs the app uses and its own
// `lang` (as TtsLanguageLabeler does), then concatenated with a short pause
// and resampled to 16 kHz mono. Writes /tmp/stt_eval/manifest.json, which
// stt_eval_sweep.dart reads for the expected text.
// Run: dart run tool/stt_eval_gen.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

const ttsDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/tts';
const outRoot = '/tmp/stt_eval';

const extra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

OfflineTts build() => OfflineTts(OfflineTtsConfig(
      model: OfflineTtsModelConfig(
        supertonic: OfflineTtsSupertonicModelConfig(
          durationPredictor: p.join(ttsDir, 'duration_predictor.int8.onnx'),
          textEncoder: p.join(ttsDir, 'text_encoder.int8.onnx'),
          vectorEstimator: p.join(ttsDir, 'vector_estimator.int8.onnx'),
          vocoder: p.join(ttsDir, 'vocoder.int8.onnx'),
          ttsJson: p.join(ttsDir, 'tts.json'),
          unicodeIndexer: p.join(ttsDir, 'unicode_indexer.bin'),
          voiceStyle: p.join(ttsDir, 'voice.bin'),
        ),
        numThreads: 8,
      ),
    ));

Uint8List wav(Float32List s, int rate) {
  final n = s.length, ds = n * 2;
  final b = Uint8List(44 + ds);
  final bd = ByteData.sublistView(b);
  void str(int o, String v) => v.codeUnits.asMap().forEach((i, c) => bd.setUint8(o + i, c));
  str(0, 'RIFF'); bd.setUint32(4, 36 + ds, Endian.little);
  str(8, 'WAVEfmt '); bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little); bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, rate, Endian.little); bd.setUint32(28, rate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little); bd.setUint16(34, 16, Endian.little);
  str(36, 'data'); bd.setUint32(40, ds, Endian.little);
  for (var i = 0; i < n; i++) bd.setInt16(44 + i * 2, (s[i] * 32767).round().clamp(-32768, 32767), Endian.little);
  return b;
}

/// A clip is one or more segments; each segment is synthesized with its own
/// `lang` (exactly as the app's TtsLanguageLabeler does), then the pieces are
/// concatenated with a short pause into a single 16 kHz mono WAV.
class Seg {
  final String lang, text;
  const Seg(this.lang, this.text);
}

class Clip {
  final String id, pair;
  final List<Seg> segs;
  const Clip(this.id, this.pair, this.segs);
}

const clips = [
  // ---- single language -----------------------------------------------------
  Clip('ru_single1', 'ru-en', [Seg('ru', 'Привет, как дела? Меня зовут Анна.')]),
  Clip('ru_single2', 'ru-en', [Seg('ru', 'Сегодня прекрасная погода, давай гулять в парке.')]),
  Clip('en_single1', 'ru-en', [Seg('en', 'Hello, how are you? My name is Anna.')]),
  Clip('en_single2', 'ru-en', [Seg('en', "The weather is nice today, let's go for a walk.")]),
  Clip('ja_single1', 'ja-en', [Seg('ja', 'こんにちは、お元気ですか？私の名前は花子です。')]),
  Clip('ja_single2', 'ja-en', [Seg('ja', '今日はいい天気ですね、散歩に行きましょう。')]),
  Clip('en_single_ja', 'ja-en', [Seg('en', 'Hello, how are you? My name is Anna.')]),
  Clip('de_single1', 'de-en', [Seg('de', 'Hallo, wie geht es dir? Mein Name ist Anna.')]),
  Clip('de_single2', 'de-en', [Seg('de', 'Das Wetter ist heute schön, lass uns spazieren gehen.')]),
  Clip('en_single_de', 'de-en', [Seg('en', 'Hello, how are you? My name is Anna.')]),
  Clip('fr_single1', 'fr-en', [Seg('fr', "Bonjour, comment ça va ? Je m'appelle Anna.")]),
  Clip('es_single1', 'es-en', [Seg('es', 'Hola, ¿cómo estás? Me llamo Anna.')]),
  Clip('it_single1', 'it-en', [Seg('it', 'Ciao, come stai? Mi chiamo Anna.')]),
  Clip('ko_single1', 'ko-en', [Seg('ko', '안녕하세요, 어떻게 지내세요? 제 이름은 영희입니다.')]),
  Clip('pt_single1', 'pt-en', [Seg('pt', 'Olá, como vai? Meu nome é Anna.')]),
  Clip('tr_single1', 'tr-en', [Seg('tr', 'Merhaba, nasılsın? Benim adım Anna.')]),
  Clip('hi_single1', 'hi-en', [Seg('hi', 'नमस्ते, आप कैसे हैं? मेरा नाम अन्ना है।')]),

  // ---- mixed (two languages in one clip) ----------------------------------
  Clip('ru_en_mix', 'ru-en', [
    Seg('ru', 'Привет! Сегодня я практикую английский.'),
    Seg('en', 'Hello, how are you? Let us practice together.'),
  ]),
  Clip('ja_en_mix', 'ja-en', [
    Seg('ja', 'こんにちは。今日は英語を練習します。'),
    Seg('en', 'Hello, how are you? Let us practice together.'),
  ]),
  Clip('de_en_mix', 'de-en', [
    Seg('de', 'Hallo! Heute übe ich Englisch.'),
    Seg('en', 'Hello, how are you? Let us practice together.'),
  ]),
  Clip('fr_en_mix', 'fr-en', [
    Seg('fr', 'Bonjour! Aujourd hui je pratique anglais.'),
    Seg('en', 'Hello, how are you? Let us practice together.'),
  ]),
  Clip('es_en_mix', 'es-en', [
    Seg('es', 'Hola! Hoy practico inglés.'),
    Seg('en', 'Hello, how are you? Let us practice together.'),
  ]),
];

Future<void> main() async {
  final raw = Directory('$outRoot/raw')..createSync(recursive: true);
  final finalDir = Directory('$outRoot/audio')..createSync(recursive: true);
  initBindings();
  final sw = Stopwatch()..start();
  final tts = build();
  stdout.writeln('TTS loaded in ${sw.elapsedMilliseconds}ms, rate=${tts.sampleRate}');

  final manifest = <Map<String, dynamic>>[];
  for (final c in clips) {
    final parts = <String>[];
    for (var i = 0; i < c.segs.length; i++) {
      final s = c.segs[i];
      final a = tts.generateWithConfig(
        text: s.text,
        config: OfflineTtsGenerationConfig(
          sid: 0, speed: 1.0, numSteps: 8,
          extra: {...extra, 'lang': s.lang},
        ),
      );
      final f = File('${raw.path}/${c.id}_$i.wav');
      f.writeAsBytesSync(wav(a.samples, a.sampleRate));
      parts.add(f.path);
      stdout.writeln('${c.id}[$i] ${s.lang} ${a.samples.length / a.sampleRate}s');
    }
    // Concatenate with a 250 ms pause between segments; resample to 16k mono.
    final out = File('${finalDir.path}/${c.id}.wav');
    if (parts.length == 1) {
      final r = await Process.run('ffmpeg', [
        '-y', '-v', 'error', '-i', parts.first,
        '-ar', '16000', '-ac', '1', out.path,
      ]);
      if (r.exitCode != 0) stderr.writeln('ffmpeg failed ${c.id}: ${r.stderr}');
    } else {
      final inputs = <String>[];
      for (final f in parts) { inputs.addAll(['-i', f]); }
      final fc = parts.asMap().entries.map((e) {
        final pad = e.key < parts.length - 1 ? ',apad=pad_dur=0.25' : '';
        return '[${e.key}:a]aresample=16000$pad[s${e.key}]';
      }).join(';') + ';' + parts.asMap().keys.map((i) => '[s$i]').join('') +
          'concat=n=${parts.length}:v=0:a=1[out]';
      final r = await Process.run('ffmpeg', [
        '-y', '-v', 'error', ...inputs, '-filter_complex', fc,
        '-map', '[out]', '-ac', '1', out.path,
      ]);
      if (r.exitCode != 0) stderr.writeln('ffmpeg failed ${c.id}: ${r.stderr}');
    }
    manifest.add({
      'id': c.id,
      'pair': c.pair,
      'langs': c.segs.map((s) => s.lang).toList(),
      'expected': c.segs.map((s) => s.text).join(' / '),
    });
  }
  File('$outRoot/manifest.json').writeAsStringSync(JsonEncoder.withIndent('  ').convert(manifest));
  tts.free();
  stdout.writeln('DONE ${manifest.length} clips in ${sw.elapsedMilliseconds}ms');
}
