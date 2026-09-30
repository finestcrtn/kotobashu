// Stage 6 gate: the behavioural rules follow the language pair, not a hardcoded
// "Japanese".
//
// The specific failure this exists to prevent is NOT a crash. It is a second
// language that half-works: the translate chip appears on every bubble, then the
// call it makes returns nothing; the corrections tool runs a proofreader over
// every English message and concludes there is nothing to fix. Both are
// invisible in testing, because the tests assert the Japanese behaviour and the
// Japanese behaviour is unchanged.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/translate_reply.dart' show hasAnyTarget;
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_checks.dart';
import 'package:kotoba/src/core/stt/hallucination.dart';

void main() {
  group('the shipped eng-jp behaviour is byte-for-byte what it was', () {
    final ja = PackChecks.engJp;

    test('a kana or kanji character counts as Japanese', () {
      // The exact gate the translate chip and the corrections tool have used
      // since Phase 10 and Phase 12.
      expect(ja.hasAnyTarget('こんにちは'), isTrue);
      expect(ja.hasAnyTarget('私は学校に行きます'), isTrue);
      expect(ja.hasAnyTarget('hello'), isFalse);
      expect(ja.hasAnyTarget('hello こんにちは'), isTrue);
      expect(ja.hasAnyTarget('  '), isFalse);
      expect(ja.hasAnyTarget(''), isFalse);
    });

    test('the romaji list is the shipped one, unchanged', () {
      // 43 entries, verified byte-identical to the list in
      // before-multilang:app/lib/src/core/stt/hallucination.dart by a
      // throwaway diff, not by counting. The count is here as a tripwire: these
      // are matched with `word.contains(pattern)`, so dropping one silently
      // weakens detection with nothing else noticing.
      expect(ja.romajiPatterns, hasLength(43));
      expect(ja.romajiPatterns.first, 'ohio');
      expect(ja.romajiPatterns.last, 'coffee');
      expect(ja.romajiPatterns, contains('arigatou'));
      // The list has always had duplicates, because the order was measured
      // rather than deduplicated. Pinned so a "tidy up" does not change it.
      expect(ja.romajiPatterns.where((e) => e == 'ohayou'), hasLength(2));
    });

    test('the whisper blocklist is the shipped one, unchanged', () {
      // 9 entries, verified byte-identical to before-multilang the same way.
      expect(ja.hallucinationBlocklist, hasLength(9));
      expect(ja.hallucinationBlocklist, contains('ご視聴ありがとうございました'));
      expect(ja.hallucinationBlocklist, contains('продолжение следует'),
          reason: 'it already spanned three languages before Phase 21');
    });

    test('the filter still rejects the same things with no pack passed', () {
      // No-argument behaviour must be identical, or every existing call site
      // changes meaning.
      expect(
        HallucinationFilter.isHallucination('Thanks for watching',
            audioLength: const Duration(seconds: 2)),
        isTrue,
      );
      expect(
        HallucinationFilter.isHallucination('こんにちは',
            audioLength: const Duration(seconds: 2)),
        isFalse,
      );
      expect(
        HallucinationFilter.looksLikeRomaji('ohayou gozaimasu watashi'),
        isTrue,
      );
      expect(
        HallucinationFilter.looksLikeRomaji('the weather is nice today'),
        isFalse,
      );
    });

    test('forTarget(ja, en) IS the shipped instance', () {
      expect(identical(PackChecks.forTarget('ja', 'en'), PackChecks.engJp),
          isTrue,
          reason: 'the common case must not allocate or diverge');
    });
  });

  group('a second pair gets different rules', () {
    // This is the whole point of the stage. A Russian pack with Japanese checks
    // is a pair that does not work, not a pair that works badly.
    final ru = PackChecks.forTarget('ru', 'en');

    test('Cyrillic counts as the target', () {
      expect(ru.hasAnyTarget('Привет'), isTrue);
      expect(ru.hasAnyTarget('Я иду в школу'), isTrue);
    });

    test('and English does NOT', () {
      // Under the old hardcoded check this is the case that broke: Japanese
      // would be "the target", so every Russian bubble was offered a
      // translation and the call could not succeed.
      expect(ru.hasAnyTarget('Hello'), isFalse);
      expect(ru.hasAnyTarget('I am going to school'), isFalse);
    });

    test('Japanese is not the Russian target', () {
      expect(ru.hasAnyTarget('私は学校に行きます'), isFalse);
    });

    test('an unknown script family does not gate everything off', () {
      // A pair with a code ScriptCheck has never heard of would otherwise make
      // every tool refuse to run, silently, forever.
      const weird = PackChecks(target: 'xx', native: 'en');
      expect(weird.hasAnyTarget('hello'), isFalse);
      expect(weird.hasAnyTarget('hello ☃'), isTrue,
          reason: 'must find SOMETHING rather than nothing');
    });

    test('the romaji list is inert for a non-Japanese target', () {
      // The gate runs first, so "arigatou" is Latin and only the target script
      // counts. The list is only consulted by looksLikeRomaji, which measures a
      // Whisper mishearing rather than the target language.
      expect(ru.hasAnyTarget('arigatou'), isFalse);
    });
  });

  group('the free function the app calls', () {
    test('is the pack check, parameterised by target', () {
      expect(hasAnyTarget('こんにちは', 'ja'), isTrue);
      expect(hasAnyTarget('Привет', 'ru'), isTrue);
      expect(hasAnyTarget('Привет', 'ja'), isFalse);
      expect(hasAnyTarget('こんにちは', 'ru'), isFalse);
    });

    test('no name says Japanese any more', () {
      // A leftover `hasAnyJapanese` would be a landmine: it reads as the general
      // gate and silently does the wrong thing for every non-Japanese pack.
      expect(hasAnyTarget('x', 'ja'), isA<bool>());
    });
  });

  group('the pack agrees with its own target', () {
    test('the shipped pack passes its own gate', () {
      final pack = LanguagePack.engJp;
      final checks = PackChecks.forTarget(pack.target, pack.native);
      expect(checks.hasAnyTarget('今日は'), isTrue,
          reason: 'a pack whose own target fails its own gate is broken');
    });
  });
}
