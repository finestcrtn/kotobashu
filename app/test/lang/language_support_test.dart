// The custom-pair picker offers the intersection of what all three on-device
// engines can handle. Supertonic 3 (TTS) is the narrowest at 31 languages;
// Whisper (STT) and the Gemma LLM cover at least that set. These tests pin the
// list so it cannot silently drift back to an arbitrary handful.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  const supertonic31 = {
    'ar',
    'bg',
    'cs',
    'da',
    'de',
    'el',
    'en',
    'es',
    'et',
    'fi',
    'fr',
    'hi',
    'hr',
    'hu',
    'id',
    'it',
    'ja',
    'ko',
    'lt',
    'lv',
    'nl',
    'pl',
    'pt',
    'ro',
    'ru',
    'sk',
    'sl',
    'sv',
    'tr',
    'uk',
    'vi',
  };

  test('the picker offers the full 31-language TTS set', () {
    expect(LanguagePair.supportedLanguages, hasLength(31));
    expect(LanguagePair.supportedLanguages.toSet(), supertonic31);
    expect(
      LanguagePair.supportedLanguages,
      hasLength(LanguagePair.supportedLanguages.toSet().length),
      reason: 'no duplicate codes',
    );
  });

  test('Chinese is not offered: the TTS model cannot speak it', () {
    expect(LanguagePair.supportedLanguages, isNot(contains('zh')));
    expect(LanguagePair.languageNames.containsKey('zh'), isFalse);
  });

  test('every offered code has a name and a script family', () {
    for (final code in LanguagePair.supportedLanguages) {
      expect(LanguagePair.languageNames[code], isNotNull, reason: code);
      expect(LanguagePair.scriptFamily[code], isNotNull, reason: code);
    }
    expect(
      LanguagePair.languageNames.keys.toSet(),
      supertonic31,
      reason: 'the name map must stay in sync with the picker',
    );
  });

  test('the new German pair uses the expected scripts', () {
    expect(LanguagePair.scriptFamily['de'], 'latin');
    expect(LanguagePair.scriptFamily['en'], 'latin');
    expect(LanguagePair.nameOf('de'), 'German');
    expect(LanguagePair.parseId('en-de'), (native: 'en', target: 'de'));
  });

  test('Cyrillic and non-Latin additions are classified correctly', () {
    expect(LanguagePair.scriptFamily['ru'], 'cyrillic');
    expect(LanguagePair.scriptFamily['bg'], 'cyrillic');
    expect(LanguagePair.scriptFamily['uk'], 'cyrillic');
    expect(LanguagePair.scriptFamily['el'], 'greek');
    expect(LanguagePair.scriptFamily['ar'], 'arabic');
    expect(LanguagePair.scriptFamily['hi'], 'devanagari');
  });
}
