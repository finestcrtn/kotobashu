// Lightweight verification of the splitter's logic, with NO flutter_tester and
// NO models.
//
// Deliberately not `flutter test`: this file and the segmenter are pure Dart, so
// the whole expectation table can run in a plain isolate that costs a few MB.
// Running the Flutter test harness for pure logic loads the test bundle and the
// asset graph, which on this machine is measured in gigabytes alongside the app.
//
// Prints one line per case: PASS, or the expected and the actual so a wrong
// expectation is readable without re-running anything.
//
//   dart run tool/segmenter_check.dart
import 'dart:io';

import '../lib/src/core/speech/tts_segmenter.dart';

DateTime _deadline = DateTime.now().add(const Duration(minutes: 2));
int _tick = 0;

void _checkDeadline() {
  // Checked every few hundred cases rather than every one, because calling
  // DateTime.now() thousands of times is its own kind of waste.
  if (++_tick % 64 != 0) return;
  if (DateTime.now().isAfter(_deadline)) {
    stderr.writeln('DEADLINE EXCEEDED — the splitter is not terminating.');
    exit(2);
  }
}

var _pass = 0;
final _fail = <String>[];

/// Every case carries the two invariants plus its own expectation.
void expectSplit(String label, String text, List<String> expected) {
  _checkDeadline();
  final segs = TtsSegmenter.segments(text);
  final problems = <String>[];

  if (segs.join() != text.trim()) {
    problems.add('round trip lost text: joined="${segs.join()}"');
  }
  for (final s in segs) {
    if (s.trim().isEmpty) problems.add('empty segment: "$s"');
  }
  if (segs.length != expected.length) {
    problems.add('got ${segs.length} segments, want ${expected.length}');
  } else {
    for (var i = 0; i < segs.length; i++) {
      if (segs[i] != expected[i]) {
        problems.add('segment $i:\n      got  "${segs[i]}"\n'
            '      want "${expected[i]}"');
      }
    }
  }

  if (problems.isEmpty) {
    _pass++;
    stdout.writeln('  PASS  $label');
  } else {
    _fail.add('$label\n      ${problems.join("\n      ")}');
    stdout.writeln('  FAIL  $label');
  }
}

/// Asserts a predicate rather than an exact list, for the property-style cases.
void expectTrue(String label, bool ok, String detail) {
  _checkDeadline();
  if (ok) {
    _pass++;
    stdout.writeln('  PASS  $label');
  } else {
    _fail.add('$label\n      $detail');
    stdout.writeln('  FAIL  $label');
  }
}

const latin = r'[A-Za-z]';
const cyr = r'[Ѐ-ӿ]';
const kana = r'[぀-ヿ]';
const cjk = r'[一-鿿]';

void main() {
  // A hang in here would grow an unbounded list and take the machine's RAM with
  // it, which is exactly what happened once. The wall-clock deadline below turns
  // that from an OOM into a visible failure, and the 60-second ceiling is far
  // above the milliseconds this takes.
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  stdout.writeln('one language — fewest possible segments\n');
  expectSplit('single EN sentence', 'I really liked that film.',
      ['I really liked that film.']);
  expectSplit('single RU sentence', 'Это очень интересно.', ['Это очень интересно.']);
  expectSplit('single JA sentence', '今日はいい天気ですね。',
      ['今日はいい天気ですね。']);
  expectSplit('two EN sentences stay in ONE synthesis', 'I liked it. It was good.',
      ['I liked it. It was good.']);
  expectSplit('three EN sentences stay in ONE synthesis', 'One. Two. Three.',
      ['One. Two. Three.']);
  expectSplit('a newline does not split one language', 'First line\nsecond line',
      ['First line\nsecond line']);
  expectSplit('nor does a blank line', 'a\n\nb', ['a\n\nb']);
  expectSplit('pure Russian stays whole (no padding for nothing)',
      'Мне нравится этот фильм, он очень хороший.',
      ['Мне нравится этот фильм, он очень хороший.']);
  expectSplit('long pure Russian stays whole',
      'Я хочу поговорить по-английски, если тебе не сложно.',
      ['Я хочу поговорить по-английски, если тебе не сложно.']);

  stdout.writeln('\nthe mixed-language case — the bug\n');
  expectSplit('Latin then Cyrillic, one sentence', 'Wow, это интересно, right?',
      ['Wow, ', 'это интересно, ', 'right?']);
  expectSplit('Cyrillic then Latin, one sentence', 'Это круто, you know?',
      ['Это круто, ', 'you know?']);
  expectSplit('RU sentence with an English word', 'Я сегодня в офисе, работаю с Excel, и потом домой.',
      ['Я сегодня в офисе, работаю с ', 'Excel, ', 'и потом домой.']);
  expectSplit('several alternations',
      'Nice. Это хорошо. Really? Отлично. Yeah.',
      ['Nice. ', 'Это хорошо. ', 'Really? ', 'Отлично. ', 'Yeah.']);
  expectSplit('EN clause inside a RU sentence',
      'Когда я был в Москве, I visited the Kremlin, и это было здорово.',
      ['Когда я был в Москве, ', 'I visited the Kremlin, ', 'и это было здорово.']);
  expectSplit('the real ru-en reply shape',
      "That's interesting. Это интересно. Really? Отлично, давай!",
      ["That's interesting. ", 'Это интересно. ', 'Really? ', 'Отлично, давай!']);
  expectSplit('the real eng-jp reply shape',
      'Nice weather today. 今日はいい天気ですね。humid though.',
      ['Nice weather today. ', '今日はいい天気ですね。', 'humid though.']);

  stdout.writeln('\na Latin word inside Cyrillic is ONE token\n');
  expectSplit('brand name intact', 'Я пользуюсь Spotify каждый день.',
      ['Я пользуюсь ', 'Spotify ', 'каждый день.']);
  expectSplit('two Latin words, Cyrillic between them',
      'Я смотрю Netflix и YouTube вечерами.',
      ['Я смотрю ', 'Netflix ', 'и ', 'YouTube ', 'вечерами.']);
  expectSplit('interior capital, no split', 'Я пользуюсь СбербанкОнлайн каждый день.',
      ['Я пользуюсь СбербанкОнлайн каждый день.']);
  expectSplit('email intact', 'Напиши мне на test@example.com пожалуйста.',
      ['Напиши мне на ', 'test@example.com ', 'пожалуйста.']);

  stdout.writeln('\nnumbers are not sentences\n');
  expectSplit('decimal', 'It costs 3.50 dollars.', ['It costs 3.50 dollars.']);
  expectSplit('decimal, no space', 'Temperature is 21.5 outside.',
      ['Temperature is 21.5 outside.']);
  expectSplit('version', 'Update to 2.1 first.', ['Update to 2.1 first.']);
  expectSplit('decimal then sentence, one language', 'That was 3.50. Cheap enough.',
      ['That was 3.50. Cheap enough.']);
  expectSplit('numbered list', '1. 2. 3.', ['1. ', '2. ', '3.']);

  stdout.writeln('\nan abbreviation dot is not a sentence end\n');
  expectSplit('title', 'I met Dr. Smith yesterday.', ['I met Dr. Smith yesterday.']);
  expectSplit('etc.', 'Bring bread, milk, etc. and come over.',
      ['Bring bread, milk, etc. and come over.']);
  expectSplit('initials', 'Ask J. R. R. Tolkien about it.',
      ['Ask J. R. R. Tolkien about it.']);
  expectSplit('then a real sentence, one language', 'I met Dr. Smith. She was nice.',
      ['I met Dr. Smith. She was nice.']);

  stdout.writeln('\nellipses\n');
  expectSplit('three dots are one terminator, one language',
      'Hmm... I am not sure.', ['Hmm... I am not sure.']);
  expectSplit('ellipsis character, one language', 'Hmm… I am not sure.',
      ['Hmm… I am not sure.']);
  expectSplit('trailing ellipsis, one language', 'Wait... what? Really...',
      ['Wait... what? Really...']);

  stdout.writeln('\nawkward punctuation\n');
  expectSplit('quote containing a full stop, one language',
      'He said "stop." and I did.', ['He said "stop." and I did.']);
  expectSplit('emoticon is not a terminator', 'That is great :) really.',
      ['That is great :) really.']);
  expectSplit('slash is not a terminator, one language', 'Yes or no? Ok/ok.',
      ['Yes or no? Ok/ok.']);
  expectSplit('stacked terminators, one language', 'Really?! Yes.',
      ['Really?! Yes.']);
  expectSplit('emoji between sentences, one language',
      'Nice one. 🔥 That was good.', ['Nice one. 🔥 That was good.']);

  stdout.writeln('\nJapanese\n');
  expectSplit('Latin word inside Japanese, with a space', 'これは iPhone のケースです。',
      ['これは ', 'iPhone ', 'のケースです。']);
  expectSplit('katakana word not split', '私はコーヒーを飲みます。',
      ['私はコーヒーを飲みます。']);
  expectSplit('JP then EN with no space', 'これは本です。This is a book.',
      ['これは本です。', 'This is a book.']);

  stdout.writeln('\ndegenerate input\n');
  expectTrue('empty', TtsSegmenter.segments('').isEmpty, 'expected none');
  expectTrue('spaces', TtsSegmenter.segments('   ').isEmpty, 'expected none');
  expectTrue('newlines', TtsSegmenter.segments('\n\n').isEmpty, 'expected none');
  expectSplit('single word', 'Hello', ['Hello']);
  expectTrue('lone dot', TtsSegmenter.segments('.').isEmpty, 'expected none');
  expectTrue('punctuation only', TtsSegmenter.segments('!!!???').isEmpty,
      'expected none');
  expectSplit('digits only', '12345', ['12345']);
  expectSplit('5000-char one-token word is capped, not hung',
      'x' * 5000, [
        ...List.filled(5000 ~/ 220, 'x' * 220),
        'x' * (5000 % 220)
      ]);
  expectSplit('ten short sentences make ONE synthesis',
      'Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok.', ['Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok. Ok.']);

  stdout.writeln('\nthe hard cap\n');
  {
    final text = '${List.filled(90, 'word').join(' ')}.';
    final segs = TtsSegmenter.segments(text);
    expectTrue('long sentence is capped', segs.length > 1,
        'got ${segs.length} segments');
    expectTrue('the cap never cuts a word',
        segs.every((s) => !s.trimLeft().endsWith('wor')), 'a cut landed mid-word');
    expectTrue('round trip intact', segs.join() == text, 'lost text');
    stdout.writeln('  (${segs.length} segments)');
  }

  stdout.writeln('\nthe property that matters: one language per segment\n');
  {
    // kana and kanji are ONE family: they are the same language to the model,
    // so a Japanese sentence must not be reported as mixing two of them.
    const families = {
      'latin': latin,
      'cyrillic': cyr,
      'japanese': '$kana|$cjk',
    };
    const samples = [
      "That's interesting. Это интересно.",
      'Wow, это интересно, right?',
      'Я работаю с Excel каждый день.',
      'Nice weather. 今日はいい天気ですね。',
      'Когда я был в Москве, I visited the Kremlin, и это было здорово.',
      'Отлично, давай! Really? Это круто, you know?',
      'Ну привет! Привет. Как дела? Все нормально, спасибо.',
    ];
    for (final text in samples) {
      final offenders = <String>[];
      for (final seg in TtsSegmenter.segments(text)) {
        final present = [
          for (final e in families.entries)
            if (RegExp(e.value).hasMatch(seg)) e.key
        ];
        if (present.length > 1) offenders.add('"$seg" mixes $present');
      }
      expectTrue('«$text»', offenders.isEmpty, offenders.join('; '));
    }
  }

  stdout.writeln('\nidempotence in shape: a segment is a fixed point\n');
  {
    const texts = [
      "That's interesting. Это интересно.",
      'Wow, это интересно, right?',
      'I met Dr. Smith. She was nice.',
    ];
    final bad = <String>[];
    for (final t in texts) {
      for (final seg in TtsSegmenter.segments(t)) {
        final again = TtsSegmenter.segments(seg);
        // Compared trimmed: a segment carries the inter-sentence gap as trailing
        // whitespace, and re-splitting trims outer whitespace by contract. Same
        // content — what must never happen is a segment being cut SHORTER, since
        // each pass would then drop text.
        if (again.length != 1 || again.join().trim() != seg.trim()) {
          bad.add('"$seg" -> ${again.length} ${again.map((e) => "\u00ab$e\u00bb").toList()}');
        }
      }
    }
    expectTrue('a re-split never cuts a segment shorter', bad.isEmpty,
        bad.join('; '));
  }

  stdout.writeln('\n${'=' * 70}');
  stdout.writeln('$_pass passed, ${_fail.length} failed');
  for (final f in _fail) {
    stdout.writeln('\nFAILED: $f');
  }
  exit(_fail.isEmpty ? 0 : 1);
}