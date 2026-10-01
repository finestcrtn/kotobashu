// Why does the app sometimes say "dot" out loud?
//
// Reported: instead of ignoring punctuation, the TTS reads it. A "." comes out
// as the word "dot". The text in the log is clean -- the segments are ordinary
// sentences with ordinary full stops -- so the question is whether the MODEL
// vocalises the characters.
//
// That is measurable without listening. If "." is spoken as a word, it costs
// roughly 300-400ms of audio. So: synthesise the same sentence with and without
// its punctuation, at the same speed, and compare durations. A full stop that is
// only a pause should cost almost nothing; a full stop that is being read will
// add real time.
//
// This is a measurement, not a demo, and the numbers are printed so a wrong
// answer is obvious.
//
//   dart run tool/tts_punct_probe.dart
import 'dart:io';

import 'package:kotoba/src/core/speech/speech_worker.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';

Future<int> _dur(String text) async {
  final w = SpeechWorker();
  await w.start(modelDir: _modelDir);
  final r = await w.synthesize(text, sid: 0, speed: 0.9);
  await w.stop();
  return r.durationMs;
}

Future<void> main() async {
  final cases = <String, List<(String, String)>>{
    // (label, text)
    'plain sentence': [
      ('with full stops', 'Pushkina Street. Got it. Just relax.'),
      ('punctuation stripped', 'Pushkina Street Got it Just relax'),
    ],
    'trailing stop': [
      ('trailing "."', 'Where to? Say where you want to go.'),
      ('no trailing stop', 'Where to? Say where you want to go'),
    ],
    'ellipsis': [
      ('"just... boring"', 'Work is just... boring sometimes.'),
      ('single stop', 'Work is just boring sometimes.'),
    ],
    'em dash': [
      ('with " — "', 'Я — водитель, ты — пассажир.'),
      ('dash removed', 'Я водитель, ты пассажир.'),
    ],
    'guillemets': [
      ('with « »', 'сценку «такси». Давай.'),
      ('guillemets removed', 'сценку такси. Давай.'),
    ],
    'punctuation alone': [
      ('just "..."', '...'),
      ('just "."', '.'),
      ('just "?"', '?'),
    ],
  };

  stdout.writeln('Does the model SPEAK punctuation, or pause on it?\n');
  stdout.writeln('A spoken "dot" costs real time. A pause costs almost none.\n');
  for (final group in cases.entries) {
    stdout.writeln('  ${group.key}');
    final results = <String, int>{};
    for (final (label, text) in group.value) {
      final d = await _dur(text);
      results[label] = d;
      stdout.writeln('    ${label.padRight(24)} ${d.toString().padLeft(6)}ms  '
          '«${text.length > 34 ? '${text.substring(0, 34)}…' : text}»');
    }
    if (results.length == 2) {
      final keys = results.keys.toList();
      final delta = results[keys[0]]! - results[keys[1]]!;
      stdout.writeln('    ${'-> difference'.padRight(24)} '
          '${delta > 0 ? '+' : ''}${delta}ms for the punctuation');
      if (delta > 250) {
        stdout.writeln('    ^^ TOO BIG for a pause. The punctuation is being '
            'SPOKEN, not heard as a pause.');
      }
    }
    stdout.writeln('');
  }
}
