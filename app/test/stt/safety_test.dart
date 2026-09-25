import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';
import 'package:kotoba/src/core/stt/hallucination.dart';

void main() {
  group('LanguagePair', () {
    test('parses from profile content', () {
      const pair = LanguagePair(target: 'ja', native_: 'en');
      expect(pair.target, 'ja');
      expect(pair.native_, 'en');
      expect(pair.allowlist, containsAll(['ja', 'en']));
    });

    test('isAllowedScript', () {
      const pair = LanguagePair(target: 'ja', native_: 'en');
      expect(pair.isAllowedScript('ja'), true);
      expect(pair.isAllowedScript('en'), true);
      expect(pair.isAllowedScript('ru'), false);
    });
  });

  group('ScriptCheck', () {
    const jaEn = LanguagePair(target: 'ja', native_: 'en');

    test('valid: Japanese only', () {
      expect(ScriptCheck.isValid('おはようございます', jaEn), true);
    });

    test('valid: English only', () {
      expect(ScriptCheck.isValid('Hello, how are you?', jaEn), true);
    });

    test('valid: mixed JA+EN', () {
      expect(ScriptCheck.isValid('えっと、how do you say 発音?', jaEn), true);
    });

    test('invalid: Cyrillic when only JA+EN expected', () {
      expect(ScriptCheck.isValid('Я не понимаю', jaEn), false);
    });

    test('invalid: Cyrillic mixed with Japanese', () {
      expect(ScriptCheck.isValid('すみません Я не понимаю', jaEn), false);
    });

    test('valid: empty text', () {
      expect(ScriptCheck.isValid('', jaEn), true);
    });

    test('valid: Korean when KR not in pair — but hangul detected', () {
      const jaKo = LanguagePair(target: 'ja', native_: 'ko');
      expect(ScriptCheck.isValid('안녕하세요', jaKo), true);
    });

    test('invalid: Korean when JA+EN pair', () {
      expect(ScriptCheck.isValid('안녕하세요', jaEn), false);
    });

    test('profileOf detects scripts', () {
      final p = ScriptCheck.profileOf('すみません Я не понимаю');
      expect(p.hasJapanese, true);
      expect(p.hasCyrillic, true);
    });
  });

  group('HallucinationFilter', () {
    test('detects known hallucination', () {
      expect(
        HallucinationFilter.isHallucination(
          'ご視聴ありがとうございました',
          audioLength: const Duration(seconds: 2),
        ),
        true,
      );
    });

    test('detects English hallucination', () {
      expect(
        HallucinationFilter.isHallucination(
          'Thank you for watching!',
          audioLength: const Duration(seconds: 2),
        ),
        true,
      );
    });

    test('passes normal text', () {
      expect(
        HallucinationFilter.isHallucination(
          'おはようございます、今日は何をするの？',
          audioLength: const Duration(seconds: 3),
        ),
        false,
      );
    });

    test('detects repetition', () {
      expect(
        HallucinationFilter.isHallucination(
          'テストテストテストテストテストテスト',
          audioLength: const Duration(seconds: 5),
        ),
        true,
      );
    });
  });

  group('Romaji detection', () {
    test('detects romaji', () {
      expect(HallucinationFilter.looksLikeRomaji('ohio gozaimasu'), true);
    });

    test('detects romaji with mixed', () {
      expect(HallucinationFilter.looksLikeRomaji('arigatou gozaimasu desu'), true);
    });

    test('does not flag normal English', () {
      expect(HallucinationFilter.looksLikeRomaji('Hello how are you today'), false);
    });

    test('does not flag Japanese kana', () {
      expect(HallucinationFilter.looksLikeRomaji('おはようございます'), false);
    });

    test('does not flag empty', () {
      expect(HallucinationFilter.looksLikeRomaji(''), false);
    });
  });
}
