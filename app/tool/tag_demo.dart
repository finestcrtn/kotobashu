// Isolated proof that the sentence splitter and the tag injector are correct,
// before either is wired into the app.
//
// Nothing here is a test-framework assertion. It prints, for a set of texts whose
// CORRECT answer is known by inspection, what the splitter found and where the
// injector put its tags. The point is to see the actual output rather than trust
// a green tick: a splitter that is off by one character still passes a
// count-only assertion, and an off-by-one tag lands mid-word, which sounds broken
// and does not throw.
//
//   dart run tool/tag_demo.dart
//   dart run tool/tag_demo.dart --chance 0.5 --repeat 0.25
//   dart run tool/tag_demo.dart --chance 0.2 --seed 3
//
// Everything here goes through the SAME functions the app would call
// (splitSentences / injectReplyTags from lib/src/core/speech/reply_tags.dart).
// The only thing missing is the call site.
import 'dart:io';
import 'dart:math';

import 'package:kotoba/src/core/speech/reply_tags.dart';

/// A text, and how many sentences it really has.
class _Case {
  final String text;
  final int expect;
  final String note;
  const _Case(this.text, this.expect, this.note);
}

const _cases = [
  // -- the common case in this app: one short reply, no punctuation ----------
  _Case('Yeah, that sounds good to me', 1, 'no terminal punctuation at all'),
  _Case('Sure', 1, 'one word'),
  _Case('I think so', 1, 'no punctuation'),

  // -- plain multi-sentence -------------------------------------------------
  _Case('That is what I meant. Do you agree', 2, 'period between'),
  _Case('Really? Yes! Fine.', 3, 'question, exclamation, period'),
  _Case('One. Two. Three', 3, 'no punctuation on the last one'),
  _Case('Wait... what now', 2, 'ellipsis is ONE boundary'),

  // -- the things that look like a sentence end and are not -----------------
  _Case('It costs 3.50 dollars', 1, 'decimal point'),
  _Case('I am on v1.13.6 right now', 1, 'version number'),
  _Case('A. B. C. is the pattern', 1, 'initials'),
  _Case('Ask Dr. smith about it', 1, 'title abbreviation'),
  _Case('Open the file config.yaml first', 1, 'file name'),
  _Case('I have 1,000 dollars', 1, 'thousands separator'),

  // -- other languages ------------------------------------------------------
  _Case('今日はいい天気ですね。明日はどうします', 2, 'Japanese 。'),
  _Case('本当に！？ そうです', 2, 'Japanese ！？ run'),
  _Case('うーん…… それで', 2, 'full-width ellipsis'),
  _Case('오늘 날씨가 좋네요. 내일도 좋을까요', 2, 'Korean'),
  _Case('Mixing English and 日本語. Second one', 2, 'mixed scripts'),

  // -- structure ------------------------------------------------------------
  _Case('first line here\nsecond line here', 2, 'newline is a boundary'),
  _Case('He said "That is fine." Then he left', 2, 'closing quote stays put'),
  _Case('...hello there', 1, 'leading ellipsis is not a sentence'),
  _Case('   ', 0, 'whitespace only'),
  _Case('', 0, 'empty'),
];

/// Long replies, to show the chance maths.
const _long = 'First thing. Second thing. Third thing. Fourth thing. Fifth.';

int main(List<String> argv) {
  String arg(String name, String fallback) {
    for (var i = 0; i < argv.length; i++) {
      if (argv[i] == '--$name' && i + 1 < argv.length) return argv[i + 1];
    }
    return fallback;
  }

  final chance = double.parse(arg('chance', '1.0'));
  final repeat = double.parse(arg('repeat', '1.0'));
  final seed = int.parse(arg('seed', '1'));

  stdout.writeln('=' * 78);
  stdout.writeln('SENTENCE SPLITTING — expected count vs what the splitter found');
  stdout.writeln('=' * 78);
  stdout.writeln('');
  var wrong = 0;
  for (final c in _cases) {
    final spans = splitSentences(c.text);
    final ok = spans.length == c.expect;
    if (!ok) wrong++;
    stdout.writeln('${ok ? 'ok  ' : 'FAIL'} '
        '${c.text.isEmpty ? '(empty)' : c.text}');
    stdout.writeln('     expected ${c.expect}, found ${spans.length}'
        '   [${c.note}]');
    for (var i = 0; i < spans.length; i++) {
      // Where a tag would go, shown against the original text so an off-by-one
      // is visible rather than implied.
      final at = spans[i].end;
      final before = c.text.substring(0, at);
      final after = c.text.substring(at);
      stdout.writeln('     ${i + 1}. ...${_tail(before)}|${_head(after)}...'
          '  insert at $at');
    }
    stdout.writeln('');
  }
  stdout.writeln(wrong == 0
      ? 'all ${_cases.length} cases match the expected sentence count'
      : '*** $wrong of ${_cases.length} CASES ARE WRONG ***');
  stdout.writeln('');

  // ---- injection -----------------------------------------------------------
  stdout.writeln('=' * 78);
  stdout.writeln('TAG INJECTION — chance=$chance repeat=$repeat seed=$seed');
  stdout.writeln('=' * 78);
  stdout.writeln('');
  for (final c in _cases.where((c) => c.expect > 0)) {
    final out = injectReplyTags(c.text,
        random: Random(seed), chance: chance, repeatChance: repeat);
    final added = out.length - c.text.length;
    stdout.writeln('in  : ${c.text}');
    stdout.writeln('out : $out');
    stdout.writeln('     +$added chars'
        '${added == 0 ? '  (no roll succeeded)' : ''}');
    stdout.writeln('');
  }

  // ---- the rate, over many rolls ------------------------------------------
  stdout.writeln('=' * 78);
  stdout.writeln('OBSERVED RATES over 2000 seeds (configured chance=$chance, '
      'repeat=$repeat)');
  stdout.writeln('=' * 78);
  stdout.writeln('');
  for (final entry in {
    'one sentence': 'Just this.',
    'two sentences': 'One thing. Two things.',
    'three sentences': 'One. Two thing. Three things.',
    'five sentences': _long,
  }.entries) {
    var tagged = 0;
    var total = 0;
    for (var s = 0; s < 2000; s++) {
      final out = injectReplyTags(entry.value,
          random: Random(s), chance: chance, repeatChance: repeat);
      if (out != entry.value) tagged++;
      total += RegExp(r'<(breath|laugh|cough)>').allMatches(out).length;
    }
    stdout.writeln('${entry.key.padRight(16)}'
        '${(tagged / 20).toStringAsFixed(1).padLeft(6)}% of replies tagged'
        '   avg ${(total / 2000).toStringAsFixed(2)} tags each');
  }
  stdout.writeln('');
  stdout.writeln('the tag pool is ${kWorkingTags.join(" ")} — the three that were');
  stdout.writeln('measured to work, and nothing else ever appears.');
  return wrong == 0 ? 0 : 1;
}

String _tail(String s) => s.length <= 14 ? s : '...${s.substring(s.length - 14)}';

String _head(String s) => s.length <= 14 ? s : '${s.substring(0, 14)}...';
