import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correct_reply.dart';

void main() {
  group('parseCorrectionJson', () {
    test('valid full object with mistakes (array explanations)', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "映画を見ました。", "explanations": ["Tense."]}');
      expect(r, isNotNull);
      expect(r!.hasMistakes, isTrue);
      expect(r.correctedMessage, '映画を見ました。');
      expect(r.explanations, ['Tense.']);
    });

    test('valid full object without mistakes', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": false, "corrected_message": "学生です。", "explanations": []}');
      expect(r, isNotNull);
      expect(r!.hasMistakes, isFalse);
      expect(r.correctedMessage, '学生です。');
      expect(r.explanations, isEmpty);
    });

    test('bool strings accepted', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": "True", "corrected_message": "x", "explanations": ["y"]}');
      expect(r, isNotNull);
      expect(r!.hasMistakes, isTrue);
    });

    test('missing keys → null', () {
      expect(
          parseCorrectionJson(
              '{"has_mistakes": true, "explanations": ["y"]}'),
          isNull);
      expect(
          parseCorrectionJson('{"corrected_message": "x", "explanations": ["y"]}'),
          isNull);
      expect(parseCorrectionJson('{"has_mistakes": false}'), isNull);
    });

    test('mistakes=true but empty explanations → null', () {
      expect(
          parseCorrectionJson(
              '{"has_mistakes": true, "corrected_message": "x", "explanations": []}'),
          isNull);
    });

    test('junk / non-JSON → null', () {
      expect(parseCorrectionJson('I think it is fine.'), isNull);
      expect(parseCorrectionJson(''), isNull);
      expect(parseCorrectionJson('{oops'), isNull);
    });

    test('fenced + chatter tolerated via fallback', () {
      final r = parseCorrectionJson(
          'Here you go:\n```json\n{"has_mistakes": false, "corrected_message": "学生です。", "explanations": []}\n```');
      expect(r, isNotNull);
      expect(r!.hasMistakes, isFalse);
    });

    test('wrong types → null', () {
      expect(
          parseCorrectionJson(
              '{"has_mistakes": "yes", "corrected_message": "x", "explanations": ["y"]}'),
          isNull);
      expect(
          parseCorrectionJson(
              '{"has_mistakes": true, "corrected_message": 42, "explanations": ["y"]}'),
          isNull);
    });
  });

  // The headline requirement of the tool: EVERY mistake gets explained, so the
  // parser must never collapse a multi-error verdict down to one entry.
  group('all-mistakes explanations', () {
    test('multi-element array is preserved in order', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "昨日映画館に行きます。", '
          '"explanations": ["cinema should be 映画館.", "行く needs 行きます."]}');
      expect(r, isNotNull);
      expect(r!.explanations, hasLength(2));
      expect(r.explanations.first, 'cinema should be 映画館.');
      expect(r.explanations.last, '行く needs 行きます.');
    });

    test('one string with newlines → one entry per line', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", '
          '"explanations": "first problem.\\nsecond problem.\\nthird problem."}');
      expect(r, isNotNull);
      expect(r!.explanations, [
        'first problem.',
        'second problem.',
        'third problem.',
      ]);
    });

    test('one string with numeric markers → split into N entries', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", '
          '"explanations": "1. wrong particle\\n2. wrong tense\\n3. wrong word"}');
      expect(r, isNotNull);
      expect(r!.explanations,
          ['wrong particle', 'wrong tense', 'wrong word']);
    });

    test('legacy singular "explanation" still accepted', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", "explanation": "が is wrong."}');
      expect(r, isNotNull);
      expect(r!.explanations, ['が is wrong.']);
    });

    test('whitespace-only entries are dropped', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", '
          '"explanations": ["a", "", "  ", "b"]}');
      expect(r, isNotNull);
      expect(r!.explanations, ['a', 'b']);
    });

    test('non-string array entries are stringified, not dropped', () {
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", '
          '"explanations": ["good one", 42, "good two"]}');
      expect(r, isNotNull);
      expect(r!.explanations, ['good one', '42', 'good two']);
    });

    test('a single explanation for a multi-mistake message is NOT rejected',
        () {
      // We cannot count mistakes from the JSON, so a 1-element array is
      // accepted — the prompt is what enforces "one per mistake". Rejecting
      // it here would drop legitimate single-mistake corrections.
      final r = parseCorrectionJson(
          '{"has_mistakes": true, "corrected_message": "x", "explanations": ["only one"]}');
      expect(r, isNotNull);
      expect(r!.explanations, hasLength(1));
    });
  });

  group('parseCorrectionText (universal plain-text contract)', () {
    const original = '昨日友達と映画を見ます。';

    test('OK means no mistakes and keeps the original message', () {
      final r = parseCorrectionText('OK', original: original)!;
      expect(r.hasMistakes, isFalse);
      expect(r.correctedMessage, original);
      expect(r.explanations, isEmpty);
      expect(parseCorrectionText('ok.', original: original)!.hasMistakes, isFalse);
    });

    test('FIX and NOTE lines are parsed', () {
      final r = parseCorrectionText(
        'FIX: 昨日友達と映画を見ました。\nNOTE: 見ます should be 見ました for past tense.',
        original: original,
      )!;
      expect(r.hasMistakes, isTrue);
      expect(r.correctedMessage, '昨日友達と映画を見ました。');
      expect(r.explanations, ['見ます should be 見ました for past tense.']);
    });

    test('tolerates fences, bullets and multiple NOTE lines', () {
      final r = parseCorrectionText(
        '```\n- FIX: 学校に行きます.\n- NOTE: particle を -> に.\nNOTE: keep the period.\n```',
        original: '学校を行きます.',
      )!;
      expect(r.correctedMessage, '学校に行きます.');
      expect(r.explanations.length, 2);
    });

    test('junk, empty and echo-less output return null', () {
      expect(parseCorrectionText('', original: original), isNull);
      expect(parseCorrectionText('I think it is fine.', original: original), isNull);
      expect(parseCorrectionText('NOTE: only a note', original: original), isNull);
    });
  });
}