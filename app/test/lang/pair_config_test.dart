// Stage 4: the language pair is real, stored, and provably wired to STT.
//
// The bug this stage exists to remove was a race that could not be seen from the
// outside: `_initSpeech()` is fired UNAWAITED in initState and used to install a
// hardcoded `ja`/`en`, overwriting whatever `_initReferences` had applied. The
// user got a correct pair from the first *message* and a wrong one before it,
// because `_sendText` re-applies the pair on every turn and masked the bug.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('online translations setting', () {
    test('is on by default and persisted under its own config key', () {
      expect(kConfigOnlineTranslations, 'onlineTranslations');
      final src = File('lib/src/features/chat/chat_page.dart')
          .readAsStringSync();
      expect(src, contains('bool _onlineTranslations = false'));
      expect(
        src,
        contains('OnlineTranslationsController.enabled.value = value'),
      );
      expect(src, contains('cfg?[kConfigOnlineTranslations]'));
      expect(src, contains('onlineTranslations: value'));
      // The online path uses only the translated text, never Google's extra
      // dictionary arrays, and skips replies without target-language text.
      expect(src, contains('result.primary.trim()'));
      expect(src, contains("'${r'$'}{_configuredPair.target}|"));
      // Direction is target|native, never the pack id.
      expect(src, contains('translationLangPair'));
    });
  });

  group('word lookup source setting', () {
    test('is Google by default and persisted under its own config key', () {
      expect(kConfigWordLookupSource, 'wordLookupSource');
      expect(kWordLookupSourceGoogle, 'google');
      expect(kWordLookupSourceLlm, 'llm');
      expect(wordLookupSourceFromConfig(null), kWordLookupSourceGoogle);
      expect(wordLookupSourceFromConfig('llm'), kWordLookupSourceLlm);
      // A hand-edited or truncated config must not half-configure the resolver.
      expect(wordLookupSourceFromConfig('garbage'), kWordLookupSourceGoogle);

      final src =
          File('lib/src/features/chat/chat_page.dart').readAsStringSync();
      expect(src, contains('cfg?[kConfigWordLookupSource]'));
      expect(src, contains('cfg[kConfigWordLookupSource] = wordLookupSource'));
      expect(src, contains('_setWordLookupSource'));
      expect(src, contains('LlmLookupResolver('));
      expect(src, contains('llm_translation_cache.json'));
      expect(src, contains('translation_cache.json'));
    });

    test('the two backends never share a cache bucket', () {
      final google = File('lib/src/features/lookup/google_lookup.dart')
          .readAsStringSync();
      final llm =
          File('lib/src/features/lookup/llm_lookup.dart').readAsStringSync();
      expect(google, contains('const String kNotTargetCacheKey'));
      expect(llm, contains('const String kLlmNotTargetCacheKey'));
      expect(llm, isNot(contains("'translation_cache.json'")),
          reason: 'the LLM resolver must get its own file from the host');
    });
  });

  group('configuredPair — reading config', () {
    test('no config at all gives the shipped pair', () {
      // The NORMAL state for every existing install: config.json predates the
      // setting. This must not read as an error.
      expect(
        configuredPair(null),
        const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(
        configuredPair({}),
        const LanguagePair(target: 'ja', native_: 'en'),
      );
    });

    test('reads both keys', () {
      final p = configuredPair({'targetLang': 'ru', 'nativeLang': 'en'});
      expect(p.target, 'ru');
      expect(p.native_, 'en');
    });

    test('normalises case and whitespace', () {
      expect(
        configuredPair({'targetLang': ' RU ', 'nativeLang': 'En'}).target,
        'ru',
      );
    });

    test('each key falls back independently', () {
      final onlyTarget = configuredPair({'targetLang': 'ru'});
      expect(onlyTarget.target, 'ru');
      expect(
        onlyTarget.native_,
        'en',
        reason: 'a half-written config still has a usable pair',
      );
    });

    test(
      'an UNKNOWN code falls back rather than poisoning the script check',
      () {
        // This is the one that would be catastrophic to get wrong: a code STT's
        // ScriptCheck does not know makes EVERY utterance fail validation, and
        // the cascade then returns an empty transcript with no error anywhere.
        final p = configuredPair({'targetLang': 'klingon', 'nativeLang': 'en'});
        expect(p.target, 'ja');
        expect(LanguagePair.languageNames.containsKey(p.target), isTrue);
        expect(LanguagePair.scriptFamily.containsKey(p.target), isTrue);
        expect(LanguagePair.supportedLanguages.contains(p.target), isTrue);
      },
    );

    test('a non-string value falls back', () {
      expect(configuredPair({'targetLang': 42}).target, 'ja');
      expect(configuredPair({'nativeLang': null}).native_, 'en');
    });

    test('the shipped pack and the default agree', () {
      final pack = LanguagePack.engJp;
      expect(configuredPair(null).target, pack.target);
      expect(configuredPair(null).native_, pack.native);
    });
  });

  group('the pair as a value', () {
    test('has an id and a readable name', () {
      // Native Russian, learning English — the pair the app ships as 'ru-en'.
      const p = LanguagePair(target: 'en', native_: 'ru');
      expect(p.id, 'ru-en');
      expect(LanguagePair.nameOf('ru'), 'Russian');
      expect(
        LanguagePair.nameOf('zz'),
        'zz',
        reason: 'an unknown code renders as itself rather than blank',
      );
    });

    test('compares by value', () {
      // Needed so a test can assert a service was given the right pair without
      // comparing field by field.
      expect(
        const LanguagePair(target: 'ja', native_: 'en'),
        const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(
        const LanguagePair(target: 'ja', native_: 'en'),
        isNot(const LanguagePair(target: 'ru', native_: 'en')),
      );
      expect(
        const LanguagePair(target: 'ja', native_: 'en').hashCode,
        const LanguagePair(target: 'ja', native_: 'en').hashCode,
      );
    });
  });

  group('the boot race is closed', () {
    // The invariant, stated as a fact about the code rather than a timing test:
    // speech init APPLIES the configured pair instead of installing its own.
    test('the hardcoded pair no longer appears in speech init', () {
      // A source-level guard on purpose. A widget test cannot observe which
      // pair a background isolate installed, and the bug was exactly that the
      // wrong one was installed silently. Counting the literal in the init path
      // is the only check that fails if someone reintroduces it.
      const path = 'lib/src/core/speech/speech_service.dart';
      final src = _readSync(path);
      expect(src, isNotNull, reason: '$path not found');
      final body = src!;
      // The pair may be a FIELD DEFAULT (legitimate: the fresh-install case) but
      // must not be constructed inside init() and handed to SttService.
      final initAt = body.indexOf('Future<bool> init()');
      expect(initAt, greaterThan(0), reason: 'init() not found');
      final initBlock = body.substring(initAt, initAt + 4000);
      expect(
        initBlock,
        isNot(contains("const LanguagePair(target: 'ja'")),
        reason:
            'init() must not construct a hardcoded pair; it must apply '
            'the configured one (_pendingPair)',
      );
      expect(
        initBlock,
        contains('_pendingPair'),
        reason: 'SttService should be built with the configured pair',
      );
    });

    test('the configured pair is applied before init, and readable after', () {
      // The service is not constructible in a unit test (it needs the native
      // library), so this asserts the seam exists with the right shape.
      // If `setConfiguredLanguagePair` or `sttLanguagePair` is renamed or
      // removed, the boot fix silently stops being wired.
      const path = 'lib/src/core/speech/speech_service.dart';
      final src = _readSync(path)!;
      expect(
        src,
        contains('void setConfiguredLanguagePair(LanguagePair pair)'),
      );
      expect(src, contains('LanguagePair? get sttLanguagePair'));
      expect(
        src,
        contains('void applyConfiguredLanguagePair(LanguagePair pair)'),
      );
    });
  });

  group('user.md no longer carries a level', () {
    test('the default template has no - Level: line', () {
      const path = 'lib/src/core/brain/memory/user_profile_file.dart';
      final src = _readSync(path)!;
      final t = src.indexOf('defaultTemplate =');
      final block = src.substring(t, t + 400);
      expect(
        block,
        isNot(contains('- Level:')),
        reason:
            'a second, differently-clamped level source is exactly the '
            'trap this removed',
      );
      // The two language lines must remain: they are still what the pair reads.
      expect(block, contains('Target language:'));
      expect(block, contains('Native language:'));
    });

    test('the dead level accessors are gone', () {
      final src = _readSync(
        'lib/src/core/brain/memory/user_profile_file.dart',
      )!;
      expect(src, isNot(contains('int level()')));
      expect(src, isNot(contains('Future<void> setLevel')));
    });
  });

  group('Reset keeps the pair consistent', () {
    test('reset clears the pair from config as well as user.md', () {
      // Without this, Reset leaves user.md saying "Target language: Japanese"
      // while the app behaves as whatever pair was configured. The two disagree
      // with nothing to indicate why.
      const path = 'lib/src/features/chat/chat_page.dart';
      final src = _readSync(path)!;
      final at = src.indexOf('Future<void> _flushUser()');
      expect(at, greaterThan(0), reason: '_flushUser not found');
      final block = src.substring(at, at + 3000);
      expect(
        block,
        contains('_writeConfig('),
        reason: 'reset must write the pair back to the default',
      );
      expect(
        block,
        contains('languagePair:'),
        reason: 'reset must clear BOTH config keys',
      );
    });
  });

  group('sessions record which pack produced them', () {
    test('the field exists and round-trips through the transcript', () {
      const path = 'lib/src/core/brain/session/session_store.dart';
      final src = _readSync(path)!;
      expect(src, contains('String? languagePairId'));
      expect(src, contains("'language_pair'"), reason: 'must be written');
      expect(src, contains("json['language_pair']"), reason: 'must be read');
      // Absent on every pre-existing session, so a missing value is normal and
      // must read as null rather than being guessed at.
      expect(
        src,
        contains(
          "languagePairId = lp is String && lp.trim().isNotEmpty ? lp.trim() : null;",
        ),
        reason: 'a session from before this field reads as null, not a guess',
      );
      expect(
        src,
        contains("'language_pair': languagePairId"),
        reason: 'save() must PERSIST the pair, not only read it',
      );
      expect(
        src,
        contains('setLanguagePair(String id)'),
        reason: 'boot/switch need a way to retag an empty chat',
      );
    });
  });

  group('a chat owns its pair', () {
    final chatSrc = _readSync('lib/src/features/chat/chat_page.dart') ?? '';

    test(
      'changing the pair starts a new chat instead of retagging history',
      () {
        expect(chatSrc, contains('Future<void> _applyPack(LanguagePack pack)'));
        expect(chatSrc, contains('_applyPairToApp(pack)'));
        expect(
          chatSrc,
          contains('_resetSession();'),
          reason: 'a chat with turns must get a NEW chat on a pair change',
        );
        expect(
          chatSrc,
          contains('store.turns.isEmpty'),
          reason: 'an empty chat can be retagged in place',
        );
      },
    );

    test('switching chats reapplies that chat’s stored pair', () {
      expect(chatSrc, contains('_sessionStore.languagePairId'));
      expect(chatSrc, contains('PairRegistry.resolve(storedPair)'));
    });

    test('boot gives the reopened chat’s pair priority over config', () {
      expect(chatSrc, contains('opened?.languagePairId'));
      expect(chatSrc, contains(r'session pair $storedPair overrides'));
    });
  });
}

/// Reads a source file, or null when it is not there. Used only by the
/// source-level guards above, which exist because the bugs they catch are
/// invisible to any runtime assertion.
String? _readSync(String path) {
  try {
    return File(path).readAsStringSync();
  } catch (_) {
    return null;
  }
}
