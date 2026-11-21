// Expectation vs reality for splitter + language labeler — no TTS, no model.
//
// Feeds mixed replies to the real splitter, labels each resulting chunk with
// fastText restricted to the active pair, and compares the whole result against
// a HAND-WRITTEN expectation. This is the stage-1 gate before any TTS wiring:
// if the labels are wrong here, no amount of TTS plumbing will fix the accent.
//
//   dart run tool/tts_language_label_probe.dart [path/to/lid.176.ftz]
library;

import 'dart:io';

import 'package:kotoba/src/core/speech/tts_language_labeler.dart';
import 'package:kotoba/src/core/speech/tts_segmenter.dart';

class _Case {
  const _Case(
    this.label,
    this.target,
    this.native,
    this.text,
    this.wantSegments,
    this.wantLabels,
  );
  final String label;
  final String target;
  final String native;
  final String text;
  final List<String> wantSegments;
  final List<String> wantLabels;
}

const cases = <_Case>[
  _Case('ru-de reported example', 'de', 'ru',
      'Ты играешь в компьютерные игры? Spielst du Computerspiele?', [
    'Ты играешь в компьютерные игры? ',
    'Spielst du Computerspiele?',
  ], ['ru', 'de']),
  _Case('ru-de reversed', 'de', 'ru',
      'Spielst du Computerspiele? Ты играешь в компьютерные игры?', [
    'Spielst du Computerspiele? ',
    'Ты играешь в компьютерные игры?',
  ], ['de', 'ru']),
  _Case('ru-de comma seam', 'de', 'ru',
      'Да, это интересно, aber ich denke schon.', [
    'Да, это интересно, ',
    'aber ich denke schon.',
  ], ['ru', 'de']),
  _Case('ru-de four alternations', 'de', 'ru',
      'Я знаю. Ich auch. И ты? Und du?', [
    'Я знаю. ',
    'Ich auch. ',
    'И ты? ',
    'Und du?',
  ], ['ru', 'de', 'ru', 'de']),
  _Case('ru-de mono German', 'de', 'ru',
      'Das ist eigentlich nicht gut. Ich denke auch.', [
    'Das ist eigentlich nicht gut. Ich denke auch.',
  ], ['de']),
  _Case('ru-de mono Russian', 'de', 'ru', 'Это интересно. Я так думаю.',
      ['Это интересно. Я так думаю.'], ['ru']),
  _Case('ru-de glued terminator', 'de', 'ru',
      'Ты играешь в компьютерные игры?Spielst du Computerspiele?', [
    'Ты играешь в компьютерные игры?',
    'Spielst du Computerspiele?',
  ], ['ru', 'de']),
  _Case('ru-de embedded Latin word', 'de', 'ru',
      'У меня iPhone сломался. Kannst du helfen?', [
    'У меня ',
    'iPhone ',
    'сломался. ',
    'Kannst du helfen?',
  ], ['ru', 'de', 'ru', 'de']),
  _Case('ru-de Cyrillic token in German', 'de', 'ru',
      'Das ist да. Ich verstehe.', [
    'Das ist ',
    'да. ',
    'Ich verstehe.',
  ], ['de', 'ru', 'de']),
  _Case('ru-de abbreviation', 'de', 'ru', 'Dr. Smith hier. Это доктор.', [
    'Dr. Smith hier. ',
    'Это доктор.',
  ], ['de', 'ru']),
  _Case('en-ru', 'ru', 'en', 'That is interesting. Это интересно.', [
    'That is interesting. ',
    'Это интересно.',
  ], ['en', 'ru']),
  _Case('ru-en', 'en', 'ru', 'Это интересно. I think so too.', [
    'Это интересно. ',
    'I think so too.',
  ], ['ru', 'en']),
  _Case('en-jp', 'ja', 'en', 'This is interesting. そう思う。', [
    'This is interesting. ',
    'そう思う。',
  ], ['en', 'ja']),
  _Case('ru-jp', 'ja', 'ru', 'Это интересно。 そう思う。', [
    'Это интересно。 ',
    'そう思う。',
  ], ['ru', 'ja']),
  _Case('en-ko', 'ko', 'en', 'That is interesting. 그래, 나도 그렇게 생각해.', [
    'That is interesting. ',
    '그래, 나도 그렇게 생각해.',
  ], ['en', 'ko']),
  _Case('en-de', 'de', 'en', 'Das ist eigentlich nicht gut. I think so too.', [
    'Das ist eigentlich nicht gut. ',
    'I think so too.',
  ], ['de', 'en']),
  _Case('en-fr', 'fr', 'en', "C'est intéressant. I think so too.", [
    "C'est intéressant. ",
    'I think so too.',
  ], ['fr', 'en']),
  _Case('en-es', 'es', 'en', 'El banco está cerrado. That is annoying.', [
    'El banco está cerrado. ',
    'That is annoying.',
  ], ['es', 'en']),
  _Case('en-it', 'it', 'en', 'Vado in banca stamattina. I need some cash.', [
    'Vado in banca stamattina. ',
    'I need some cash.',
  ], ['it', 'en']),
  _Case('en-pt', 'pt', 'en', 'Vou ao banco hoje. That should be quick.', [
    'Vou ao banco hoje. ',
    'That should be quick.',
  ], ['pt', 'en']),
  _Case('en-ar', 'ar', 'en', 'That is interesting. هذا مثير للاهتمام.', [
    'That is interesting. ',
    'هذا مثير للاهتمام.',
  ], ['en', 'ar']),
  _Case('en-hi', 'hi', 'en', 'That is interesting. यह दिलचस्प है।', [
    'That is interesting. ',
    'यह दिलचस्प है।',
  ], ['en', 'hi']),
  _Case('en-de mono English', 'de', 'en',
      'The weather is nice. We should go outside.', [
    'The weather is nice. ',
    'We should go outside.',
  ], ['en', 'en']),
];

Future<void> main(List<String> args) async {
  final path = args.isNotEmpty ? args.first : 'assets/lid.176.ftz';
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError('model not found: $path — run from C:\\repo\\app');
  }
  final labeler = TtsLanguageLabeler();
  await labeler.load(file.readAsBytesSync());
  print('model loaded: ${file.lengthSync()} bytes');

  var failed = 0;
  for (final c in cases) {
    final segments = TtsSegmenter.segments(
      c.text,
      target: c.target,
      native: c.native,
    );
    final labels = [
      for (final s in segments)
        labeler.label(s, target: c.target, native: c.native),
    ];
    final segmentsOk = _same(segments, c.wantSegments);
    final labelsOk = _same(labels, c.wantLabels);
    final ok = segmentsOk && labelsOk;
    if (!ok) failed++;
    print('${ok ? 'PASS' : 'FAIL'} ${c.label} (${c.native}/${c.target})');
    print('  segments  want: ${c.wantSegments.map((s) => '«$s»').join(' ')}');
    print('  segments  got : ${segments.map((s) => '«$s»').join(' ')}');
    print('  labels    want: ${c.wantLabels.join(', ')}');
    print('  labels    got : ${labels.join(', ')}');
  }
  print('');
  print(failed == 0
      ? 'ALL ${cases.length} CASES OK'
      : '$failed/${cases.length} CASES FAILED');
  if (failed > 0) throw StateError('language label probe failed');
}

bool _same<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
