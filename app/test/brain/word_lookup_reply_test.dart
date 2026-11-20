// The universal word-lookup tool: structured plain-text parsing and the
// app-side gate for native-language taps.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/lookup_reply.dart';
import 'package:kotoba/src/core/brain/prompts/word_lookup_prompt.dart';

void main() {
  group('parseWordLookup', () {
    test('parses POS, meaning and distinct alternative senses', () {
      final a = parseWordLookup(
        'POS: noun\nMEANING: bank; a financial institution\n'
        'ALSO: bench in a park',
        sourceWord: 'banco',
      );
      expect(a, isNotNull);
      expect(a!.pos, 'noun');
      expect(a.meaning, 'bank; a financial institution');
      expect(a.alternatives, ['bench in a park']);
      expect(a.senses, hasLength(2));
    });

    test('accepts lower-case labels, bullets and a fenced reply', () {
      final a = parseWordLookup(
        '```text\n- pos: verb\n- meaning: to withdraw\n- also: to remove\n```',
        sourceWord: '下ろした',
      );
      expect(a!.pos, 'verb');
      expect(a.meaning, 'to withdraw');
      expect(a.alternatives, ['to remove']);
    });

    test('the sentinel and an exact echo mean no card', () {
      expect(parseWordLookup('(none)', sourceWord: ' bank '), isNull);
      expect(parseWordLookup('MEANING: bank', sourceWord: 'bank'), isNull);
    });

    test('a single bare line is accepted; ambiguous bare lines are not', () {
      expect(parseWordLookup('very', sourceWord: 'とても')!.meaning, 'very');
      expect(parseWordLookup('one\ntwo\nthree', sourceWord: 'x'), isNull);
    });

    test('caps senses and rejects non-ASCII POS labels', () {
      final a = parseWordLookup(
        'POS: существительное\nMEANING: first\nALSO: second\n'
        'ALSO: third\nALSO: fourth\nALSO: fifth',
        sourceWord: 'слово',
      );
      expect(a!.pos, isNull);
      expect(a.alternatives, hasLength(3));
      expect(a.senses, hasLength(4));
    });

    test('strips markup and trims very long senses', () {
      final a = parseWordLookup(
        'MEANING: <b>bright</b> ${'x' * 120}',
        sourceWord: '明るい',
      );
      expect(a!.meaning, startsWith('bright'));
      expect(a.meaning.length, lessThanOrEqualTo(80));
    });
  });

  group('the app-side gate', () {
    test('different-script pairs skip native words without a call', () {
      expect(shouldLookupWord('銀行', 'ja', 'ru'), isTrue);
      expect(shouldLookupWord('привет', 'ja', 'ru'), isFalse);
      expect(shouldLookupWord('안녕', 'ko', 'en'), isTrue);
      expect(shouldLookupWord('hello', 'ko', 'en'), isFalse);
    });

    test('same-script pairs defer to the prompt', () {
      // A single Latin word cannot be classified reliably, so both reach the
      // model and the prompt answers (none) for native text.
      expect(shouldLookupWord('hola', 'es', 'en'), isTrue);
      expect(shouldLookupWord('hello', 'es', 'en'), isTrue);
      expect(shouldLookupWord('   ', 'es', 'en'), isFalse);
    });
  });

  group('Japanese reading annotation', () {
    test('the injector is applied ONLY for a Japanese target', () {
      expect(lookupPromptForTarget(wordLookupPrompt, 'ja'),
          contains('READING: <the reading of the clicked word in HIRAGANA>'));
      for (final code in ['es', 'fr', 'de', 'it', 'pt', 'ko', 'ru', 'en']) {
        expect(lookupPromptForTarget(wordLookupPrompt, code), wordLookupPrompt,
            reason: 'no Japanese annotation for $code');
      }
    });

    test('a kana READING line is parsed and romaji is rejected', () {
      final a = parseWordLookup(
        'POS: noun\nMEANING: bank\nREADING: ぎんこう',
        sourceWord: '銀行',
      );
      expect(a!.reading, 'ぎんこう');
      final romaji = parseWordLookup(
        'MEANING: bank\nREADING: ginkou',
        sourceWord: '銀行',
      );
      expect(romaji!.reading, isNull);
    });
  });

  group('the central prompt', () {
    test('fills all four slots and has no unfilled braces', () {
      final filled = fillWordLookupPrompt(
        wordLookupPrompt,
        nativeLanguage: 'Russian',
        targetLanguage: 'Japanese',
        sentence: '銀行に行った。',
        word: '銀行',
      );
      for (final slot in ['{native}', '{target}', '{sentence}', '{word}']) {
        expect(filled, isNot(contains(slot)));
      }
      expect(filled, contains('Russian'));
      expect(filled, contains('Japanese'));
      expect(filled, contains('銀行に行った。'));
      expect(filled, contains('MEANING:'));
      expect(filled, contains('(none)'));
    });
  });
}
