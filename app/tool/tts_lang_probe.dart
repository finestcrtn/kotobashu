// Phase-0 probe: does Supertonic 3 honour extra['lang'] on this exact build?
//
// Renders the SAME text with no lang, with the correct lang, with a wrong lang,
// and with the mixed-language `na` tag. Listen to the WAVs; if "de" and "en"
// sound different, the per-segment label can fix the accent. If all four are
// identical, this native plugin ignores the key and the TTS plan must change.
//
//   dart run tool/tts_lang_probe.dart <model-dir> <out-dir>
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

const baseExtra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

Future<void> main(List<String> args) async {
  initBindings();
  final dir = args.isNotEmpty
      ? args.first
      : 'C:/Users/kusoge/AppData/Local/com.kotoba/kotoba/models/tts';
  final out = args.length > 1 ? args[1] : '${Directory.systemTemp.path}/tts-lang';
  Directory(out).createSync(recursive: true);

  final tts = OfflineTts(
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
        numThreads: 8,
      ),
    ),
  );

  const renderings = [
    ('de-german-text', 'Spielst du Computerspiele?', 'de'),
    ('en-german-text', 'Spielst du Computerspiele?', 'en'),
    ('none-german-text', 'Spielst du Computerspiele?', null),
    ('na-german-text', 'Spielst du Computerspiele?', 'na'),
    ('de-mixed-text', 'У меня iPhone сломался. Ich helfe dir.', 'de'),
    ('ru-mixed-text', 'У меня iPhone сломался. Ich helfe dir.', 'ru'),
    ('na-mixed-text', 'У меня iPhone сломался. Ich helfe dir.', 'na'),
  ];

  for (final (name, text, lang) in renderings) {
    final audio = tts.generateWithConfig(
      text: text,
      config: OfflineTtsGenerationConfig(
        sid: 0,
        speed: 0.9,
        numSteps: 8,
        extra: {
          ...baseExtra,
          if (lang != null) 'lang': lang,
        },
      ),
    );
    final file = File(p.join(out, '$name.wav'));
    file.writeAsBytesSync(encodeWav(audio.samples, audio.sampleRate));
    print('$name lang=${lang ?? "(unset)"} -> ${file.path} '
        '(${audio.samples.length} samples)');
  }
  print('listen to the files in $out');
}
