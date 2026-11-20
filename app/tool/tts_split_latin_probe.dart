// Direct TTS-splitter QA — no TTS, no model needed.
//
// Feeds mixed-language replies to the isolated splitter and prints the
// segments. The contract under test: a reply that mixes two Latin-script
// languages must be split into parts, each containing ONE language. A
// single-script non-Latin reply must stay a single segment.
//
//   dart run tool/tts_split_latin_probe.dart
library;

import 'package:kotoba/src/core/speech/tts_segmenter.dart';

class _Case {
  const _Case(this.label, this.text, this.target, this.native, this.wantSplit);
  final String label;
  final String text;
  final String target;
  final String native;
  final bool wantSplit;
}

const cases = <_Case>[
  _Case(
    'en-fr two sentences',
    "C'est intéressant. I think so too.",
    'fr',
    'en',
    true,
  ),
  _Case(
    'en-fr target first then native',
    'Je vais au cinéma ce soir. Sounds fun! What time?',
    'fr',
    'en',
    true,
  ),
  _Case(
    'en-es',
    'El banco está cerrado hoy. That is annoying. Let us go tomorrow.',
    'es',
    'en',
    true,
  ),
  _Case(
    'en-de',
    'Das ist eigentlich nicht gut. I think so too.',
    'de',
    'en',
    true,
  ),
  _Case(
    'en-it',
    'Vado in banca stamattina. I need some cash first.',
    'it',
    'en',
    true,
  ),
  _Case(
    'en-pt',
    'Vou ao banco esta manhã. That should be quick.',
    'pt',
    'en',
    true,
  ),
  _Case(
    'ru-jp mixed scripts',
    'Это интересно。 そう思う。',
    'ja',
    'ru',
    true,
  ),
  _Case(
    'mono Japanese must stay whole',
    '今日はいい天気ですね。映画を見に行きましょう。',
    'ja',
    'en',
    false,
  ),
  _Case(
    'mono Korean must stay whole',
    '오늘 날씨가 좋아요. 영화를 볼까요?',
    'ko',
    'en',
    false,
  ),
  _Case(
    'mono Russian must stay whole',
    'Сегодня хорошая погода. Давай смотреть фильм.',
    'ru',
    'en',
    false,
  ),
  // A Latin/Latin pair splits at EVERY sentence, even when the reply happens
  // to be monolingual. That is deliberate: one language per synthesis is what
  // prevents the foreign accent, and the cost is a few more short TTS calls.
  _Case(
    'mono French splits per sentence',
    "Aujourd'hui il fait beau. Allons voir un film.",
    'fr',
    'en',
    true,
  ),
  _Case(
    'mono English splits per sentence',
    'The weather is nice today. Let us watch a film.',
    'en',
    'fr',
    true,
  ),
  _Case(
    'newline separator',
    'C est la vie.\nI know, right?',
    'fr',
    'en',
    true,
  ),
  _Case(
    'no terminal punctuation',
    'Je vais au cinéma. I think that is a great plan',
    'fr',
    'en',
    true,
  ),
  _Case(
    'abbreviation is not a sentence end',
    'Dr. Smith arrived today. Il est déjà là.',
    'en',
    'fr',
    true,
  ),
  _Case(
    'decimal is not a sentence end',
    'The score is 3.5 today. C est bien.',
    'en',
    'fr',
    true,
  ),
];

void main() {
  var failures = 0;
  for (final c in cases) {
    final parts = TtsSegmenter.segments(
      c.text,
      target: c.target,
      native: c.native,
    );
    final split = parts.length > 1;
    final ok = split == c.wantSplit &&
        parts.join() == c.text.trim() &&
        parts.every((p) => p.trim().isNotEmpty);
    if (!ok) failures++;
    print('${ok ? 'PASS' : 'FAIL'} ${c.label} '
        '(wantSplit=${c.wantSplit}, got ${parts.length} part(s))');
    for (final p in parts) {
      print('   [$p]');
    }
  }
  print(failures == 0 ? 'ALL OK' : '$failures FAILURES');
}
