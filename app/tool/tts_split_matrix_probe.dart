// Direct TTS-splitter QA across script families — no TTS, no model needed.
//
// Feeds realistic mixed replies to the isolated splitter and asserts the exact
// synthesis units. Two rules are under test:
//   * cross-script pairs (ru-de, en-ru, en-jp, ru-jp, en-ko …) cut where the
//     WRITING SYSTEM changes, regardless of sentence punctuation;
//   * Latin/Latin pairs (en-de, en-fr …) cut at sentence terminators, because
//     two Latin languages cannot be told apart by script.
//
//   dart run tool/tts_split_matrix_probe.dart
library;

import 'package:kotoba/src/core/speech/tts_segmenter.dart';

class _Case {
  const _Case(this.label, this.target, this.native, this.text, this.want);
  final String label;
  final String target;
  final String native;
  final String text;
  final List<String> want;
}

const cases = <_Case>[
  // --- ru-de: the reported failure ---------------------------------------
  _Case('ru-de q-then-german', 'de', 'ru',
      'Ты играешь в компьютерные игры? Spielst du Computerspiele?', [
    'Ты играешь в компьютерные игры? ',
    'Spielst du Computerspiele?',
  ]),
  _Case('ru-de german-then-russian', 'de', 'ru',
      'Spielst du Computerspiele? Ты играешь в компьютерные игры?', [
    'Spielst du Computerspiele? ',
    'Ты играешь в компьютерные игры?',
  ]),
  _Case('ru-de comma seam', 'de', 'ru',
      'Да, это интересно, aber ich denke schon.', [
    'Да, это интересно, ',
    'aber ich denke schon.',
  ]),
  _Case('ru-de four alternations', 'de', 'ru',
      'Я знаю. Ich auch. И ты? Und du?', [
    'Я знаю. ',
    'Ich auch. ',
    'И ты? ',
    'Und du?',
  ]),
  _Case('ru-de mono German stays one', 'de', 'ru',
      'Das ist eigentlich nicht gut. Ich denke auch.', [
    'Das ist eigentlich nicht gut. Ich denke auch.',
  ]),
  _Case('ru-de mono Russian stays one', 'de', 'ru',
      'Это интересно. Я так думаю.', [
    'Это интересно. Я так думаю.',
  ]),
  _Case('ru-de umlauts', 'de', 'ru',
      'Сейчас иду. Ich gehe jetzt, später vielleicht ins Kino.', [
    'Сейчас иду. ',
    'Ich gehe jetzt, später vielleicht ins Kino.',
  ]),
  _Case('ru-de embedded Latin word', 'de', 'ru',
      'У меня iPhone сломался. Kannst du helfen?', [
    'У меня ',
    'iPhone ',
    'сломался. ',
    'Kannst du helfen?',
  ]),

  // --- en-ru / ru-en ------------------------------------------------------
  _Case('en-ru', 'ru', 'en', 'That is interesting. Это интересно.', [
    'That is interesting. ',
    'Это интересно.',
  ]),
  _Case('ru-en', 'en', 'ru', 'Это интересно. I think so too.', [
    'Это интересно. ',
    'I think so too.',
  ]),
  _Case('ru-en comma seam', 'en', 'ru', 'Да, но I disagree, честно.', [
    'Да, но ',
    'I disagree, ',
    'честно.',
  ]),

  // --- en-jp / ru-jp ------------------------------------------------------
  _Case('en-jp', 'ja', 'en', 'This is interesting. そう思う。', [
    'This is interesting. ',
    'そう思う。',
  ]),
  _Case('ru-jp', 'ja', 'ru', 'Это интересно。 そう思う。', [
    'Это интересно。 ',
    'そう思う。',
  ]),
  _Case('ru-jp kana+kanji stay together', 'ja', 'ru',
      '今日はいい天気ですね。Это правда。', [
    '今日はいい天気ですね。',
    'Это правда。',
  ]),

  // --- en-ko --------------------------------------------------------------
  _Case('en-ko', 'ko', 'en', 'That is interesting. 그래, 나도 그렇게 생각해.', [
    'That is interesting. ',
    '그래, 나도 그렇게 생각해.',
  ]),

  // --- Latin/Latin pairs: one synthesis per sentence ---------------------
  _Case('en-de', 'de', 'en', 'Das ist eigentlich nicht gut. I think so too.', [
    'Das ist eigentlich nicht gut. ',
    'I think so too.',
  ]),
  _Case('en-fr', 'fr', 'en', "C'est intéressant. I think so too.", [
    "C'est intéressant. ",
    'I think so too.',
  ]),
  _Case('en-es', 'es', 'en', 'El banco está cerrado. That is annoying.', [
    'El banco está cerrado. ',
    'That is annoying.',
  ]),
  _Case('en-it', 'it', 'en', 'Vado in banca stamattina. I need some cash.', [
    'Vado in banca stamattina. ',
    'I need some cash.',
  ]),
  _Case('en-pt', 'pt', 'en', 'Vou ao banco hoje. That should be quick.', [
    'Vou ao banco hoje. ',
    'That should be quick.',
  ]),
  _Case('en-de mono English still per sentence', 'de', 'en',
      'The weather is nice. We should go outside.', [
    'The weather is nice. ',
    'We should go outside.',
  ]),

  // --- edge cases ---------------------------------------------------------
  _Case('ru-de no space after terminator', 'de', 'ru',
      'Ты играешь в компьютерные игры?Spielst du Computerspiele?', [
    'Ты играешь в компьютерные игры?',
    'Spielst du Computerspiele?',
  ]),
  _Case('ru-de newline separator', 'de', 'ru',
      'Ты играешь в компьютерные игры?\nSpielst du Computerspiele?', [
    'Ты играешь в компьютерные игры?\n',
    'Spielst du Computerspiele?',
  ]),
  _Case('ru-de em dash separator', 'de', 'ru',
      'Ты играешь — Spielst du?', [
    'Ты играешь — ',
    'Spielst du?',
  ]),
  _Case('ru-de latin token inside Russian', 'de', 'ru',
      'У меня iPhone сломался. Kannst du helfen?', [
    'У меня ',
    'iPhone ',
    'сломался. ',
    'Kannst du helfen?',
  ]),
  _Case('ru-de Cyrillic token inside German', 'de', 'ru',
      'Das ist да. Ich verstehe.', [
    'Das ist ',
    'да. ',
    'Ich verstehe.',
  ]),
  _Case('ru-de decimals stay whole', 'de', 'ru',
      'Это 3.5. Das ist 3.5.', [
    'Это 3.5. ',
    'Das ist 3.5.',
  ]),
  _Case('ru-de quotes stay balanced', 'de', 'ru',
      'Он сказал "привет". Sie sagte "Hallo".', [
    'Он сказал "привет". ',
    'Sie sagte "Hallo".',
  ]),
  _Case('ru-de abbreviation', 'de', 'ru',
      'Dr. Smith hier. Это доктор.', [
    'Dr. Smith hier. ',
    'Это доктор.',
  ]),
  _Case('en-ru no space after terminator', 'ru', 'en',
      'That is interesting.Это интересно.', [
    'That is interesting.',
    'Это интересно.',
  ]),
  _Case('en-jp no space after full stop', 'ja', 'en',
      'This is interesting.そう思う。', [
    'This is interesting.',
    'そう思う。',
  ]),
  _Case('en-ko mono Korean stays one', 'ko', 'en',
      '그래. 나도 그렇게 생각해.', [
    '그래. 나도 그렇게 생각해.',
  ]),
  _Case('en-ar mixed', 'ar', 'en', 'That is interesting. هذا مثير للاهتمام.', [
    'That is interesting. ',
    'هذا مثير للاهتمام.',
  ]),
  _Case('en-el mixed', 'el', 'en', 'That is interesting. Αυτό είναι ενδιαφέρον.', [
    'That is interesting. ',
    'Αυτό είναι ενδιαφέρον.',
  ]),
  _Case('en-hi mixed', 'hi', 'en', 'That is interesting. यह दिलचस्प है।', [
    'That is interesting. ',
    'यह दिलचस्प है।',
  ]),
];

void main() {
  var failed = 0;
  for (final c in cases) {
    final got = TtsSegmenter.segments(c.text, target: c.target, native: c.native);
    final ok = _same(got, c.want);
    if (!ok) failed++;
    print('${ok ? 'PASS' : 'FAIL'} ${c.label} (${c.target}/${c.native})');
    print('  want: ${c.want.map((s) => '«$s»').join(' ')}');
    print('  got : ${got.map((s) => '«$s»').join(' ')}');
  }
  print('');
  print(failed == 0
      ? 'ALL ${cases.length} CASES OK'
      : '$failed/${cases.length} CASES FAILED');
  if (failed > 0) throw StateError('splitter matrix failed');
}

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
