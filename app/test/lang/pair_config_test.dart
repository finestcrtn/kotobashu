import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('online translations setting', () {
    test('is on by default and persisted under its own config key', () {
      expect(kConfigOnlineTranslations, 'onlineTranslations');
      final src = File('lib/src/features/chat/chat_page.dart')
          .readAsStringSync();
      expect(
        src,
        contains('OnlineTranslationsController.enabled.value = value'),
      );
      expect(src, contains('cfg?[kConfigOnlineTranslations]'));
      expect(src, contains('result.primary.trim()'));
    });
  });

  group('word lookup source setting', () {
    test('is Google by default and persisted under its own config key', () {
      expect(kConfigWordLookupSource, 'wordLookupSource');
      expect(kWordLookupSourceGoogle, 'google');
      expect(kWordLookupSourceLlm, 'llm');
      expect(wordLookupSourceFromConfig(null), kWordLookupSourceGoogle);
      expect(wordLookupSourceFromConfig('llm'), kWordLookupSourceLlm);
      expect(wordLookupSourceFromConfig('garbage'), kWordLookupSourceGoogle);
      final src = File('lib/src/features/chat/chat_page.dart')
          .readAsStringSync();
      expect(src, contains('cfg?[kConfigWordLookupSource]'));
      expect(src, contains('LlmLookupResolver('));
      expect(src, contains('llm_translation_cache.json'));
      expect(src, contains('translation_cache.json'));
    });
  });

  group('configuredPair — reading config', () {
    test('no config gives the shipped pair', () {
      expect(configuredPair(null), const LanguagePair(target: 'ja', native_: 'en'));
      expect(configuredPair({}), const LanguagePair(target: 'ja', native_: 'en'));
    });

    test('reads both keys, normalises case and whitespace', () {
      final p = configuredPair({'targetLang': ' RU ', 'nativeLang': 'En'});
      expect(p.target, 'ru');
      expect(p.native_, 'en');
    });

    test('each key falls back independently', () {
      final onlyTarget = configuredPair({'targetLang': 'ru'});
      expect(onlyTarget.target, 'ru');
      expect(onlyTarget.native_, 'en');
    });

    test('unknown or non-string codes fall back safely', () {
      final p = configuredPair({'targetLang': 'klingon', 'nativeLang': 'en'});
      expect(p.target, 'ja');
      expect(LanguagePair.supportedLanguages.contains(p.target), isTrue);
      expect(configuredPair({'targetLang': 42}).target, 'ja');
    });

    test('every supported target/native pair is selectable', () {
      expect(LanguagePair.supportedLanguages.length, 31);
      for (final target in LanguagePair.supportedLanguages) {
        for (final native in LanguagePair.supportedLanguages) {
          if (target == native) continue;
          final p = configuredPair({'targetLang': target, 'nativeLang': native});
          expect(p.target, target);
          expect(p.native_, native);
        }
      }
    });
  });

  group('pairFromStoredId', () {
    test('parses canonical native-target ids', () {
      expect(pairFromStoredId('en-ja'), const LanguagePair(target: 'ja', native_: 'en'));
      expect(pairFromStoredId('ru-en'), const LanguagePair(target: 'en', native_: 'ru'));
      expect(pairFromStoredId('en-uk'), const LanguagePair(target: 'uk', native_: 'en'));
    });

    test('maps the legacy eng-jp pack id', () {
      expect(pairFromStoredId('eng-jp'), const LanguagePair(target: 'ja', native_: 'en'));
    });

    test('rejects unknown or same-language ids', () {
      expect(pairFromStoredId(null), isNull);
      expect(pairFromStoredId(''), isNull);
      expect(pairFromStoredId('en-en'), isNull);
      expect(pairFromStoredId('xx-yy'), isNull);
    });
  });
}
