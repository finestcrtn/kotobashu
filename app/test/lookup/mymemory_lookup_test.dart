// The translation backend: one network call per distinct word, an instant card
// with status states, negative caching for misses, and no network for repeats.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/boundary_oracle.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/mymemory_lookup.dart';

class _FakeFetcher implements MyMemoryFetcher {
  final calls = <String>[];
  Map<String, dynamic> Function(String word, String pair)? handler;

  @override
  Future<Map<String, dynamic>> fetch(String word, String langPair) async {
    calls.add('$langPair:$word');
    if (handler != null) return handler!(word, langPair);
    return {
      'responseStatus': 200,
      'responseData': {'translatedText': 'you'},
      'matches': [
        {'translation': 'you', 'quality': 74},
        {'translation': 'you ', 'quality': 74},
        {'translation': 'MYMEMORY WARNING: quota', 'quality': 0},
        {'translation': 'du', 'quality': 0},
      ],
    };
  }
}

/// Stands in for LookupEngine without a 600 MB dictionary. The contract under
/// test: the popup spans the headword, and the API is asked for the dictionary's
/// English gloss in the native language.
class _Oracle implements WordBoundaryOracle {
  /// When true, behaves like a lexicon that finds no Japanese at this tap.
  bool noMatch = false;

  @override
  LookupResult? resolve(String text, int tapIndex) {
    if (noMatch) return null;
    return LookupResult(
      source: 'とても',
      start: 0,
      end: 3,
      entries: [
        TermEntry(
          expression: 'とても',
          reading: '',
          definitionTags: '',
          rules: '',
          score: 0,
          glossary: const [TextGloss('very')],
          sequence: 0,
          termTags: '',
          dictionary: 'Jitendex',
        ),
      ],
    );
  }
}

void main() {
  late Directory tmp;
  late _FakeFetcher fetcher;
  late MyMemoryResolver resolver;

  MyMemoryResolver build() => MyMemoryResolver(
    langPair: 'de|en',
    languageName: 'German',
    cacheFile: File('${tmp.path}/cache.json'),
    fetcher: fetcher,
  );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mymemory');
    fetcher = _FakeFetcher();
    resolver = build();
    await resolver.loadCache();
  });

  tearDown(() async {
    resolver.dispose();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('a cold tap needs loading, then becomes a real definition', () async {
    expect(resolver.showsLoadingCard, isTrue);
    expect(resolver.resolveSync('Hast du das?', 5), isNull);
    expect(resolver.isKnownMiss('Hast du das?', 5), isFalse);

    final result = await resolver.resolveAsync('Hast du das?', 5);
    expect(result!.presentation, LookupCardPresentation.definition);
    expect(result.primary.expression, 'du');
    expect(result.primary.glossTexts, ['you']);
    expect(result.start, 5);
    expect(result.end, 7);
    expect(fetcher.calls, ['de|en:du']);

    expect(resolver.resolveSync('du', 0)!.primary.glossTexts, ['you']);
    expect(fetcher.calls, hasLength(1));
  });

  test('trims, dedupes and drops noise, keeping five translations', () async {
    fetcher.handler = (word, pair) => {
      'responseStatus': 200,
      'responseData': {'translatedText': 'fast'},
      'matches': [
        {'translation': 'quick', 'quality': 74},
        {'translation': 'quickly', 'quality': 74},
        {'translation': 'rapid', 'quality': 74},
        {'translation': 'speedy', 'quality': 74},
        {'translation': 'FAST', 'quality': 74},
        {'translation': 'schnell', 'quality': 74},
        {'translation': 'MYMEMORY WARNING: bad', 'quality': 74},
        {'translation': '<b>brief</b>', 'quality': 74},
        {'translation': 'junk fragment...', 'quality': 0},
      ],
    };
    final result = await resolver.resolveAsync('schnell', 0);
    expect(result!.primary.glossTexts, [
      'fast',
      'quick',
      'quickly',
      'rapid',
      'speedy',
    ]);
  });

  test(
    'an echoed query becomes a no-definition card and a silent cached miss',
    () async {
      fetcher.handler = (word, pair) => {
        'responseStatus': 200,
        'responseData': {'translatedText': word},
        'matches': [
          {'translation': word},
        ],
      };
      final first = await resolver.resolveAsync('strawberry', 0);
      expect(first!.presentation, LookupCardPresentation.noDefinition);
      expect(first.presentationDetail, 'German');
      expect(fetcher.calls, hasLength(1));

      // A repeat tap opens nothing at all.
      expect(resolver.isKnownMiss('strawberry', 0), isTrue);
      expect(resolver.resolveSync('strawberry', 0), isNull);
      expect(await resolver.resolveAsync('strawberry', 0), isNotNull);
      expect(fetcher.calls, hasLength(1), reason: 'miss was cached');
    },
  );

  test('offline shows an error card that is NOT cached', () async {
    fetcher.handler = (_, __) => throw SocketException('offline');
    final first = await resolver.resolveAsync('du', 0);
    expect(first!.presentation, LookupCardPresentation.error);
    expect(first.presentationDetail, contains('No connection'));
    expect(resolver.isKnownMiss('du', 0), isFalse);

    fetcher.handler = (_, __) => {
      'responseStatus': 200,
      'responseData': {'translatedText': 'you'},
      'matches': [],
    };
    final retry = await resolver.resolveAsync('du', 0);
    expect(retry!.presentation, LookupCardPresentation.definition);
    expect(fetcher.calls, hasLength(2), reason: 'offline was not cached');
  });

  test('cache keys are case-insensitive', () async {
    await resolver.resolveAsync('HAUS', 0);
    expect(fetcher.calls, ['de|en:HAUS']);
    expect(resolver.resolveSync('haus', 0), isNotNull);
    expect(fetcher.calls, hasLength(1));
  });

  test('the cache survives a restart', () async {
    await resolver.resolveAsync('du', 0);
    final fresh = build();
    await fresh.loadCache();
    expect(fresh.resolveSync('du', 0)!.primary.glossTexts, ['you']);
    expect(fetcher.calls, hasLength(1));
    fresh.dispose();
  });

  test('language codes map to the API codes for all supported pairs', () {
    for (final code in [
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
    ]) {
      expect(myMemoryLanguageCode(code), code, reason: code);
    }
    expect(
      myMemoryLanguageCode('zz'),
      'zz',
      reason: 'unknown code passes through',
    );
  });

  test('saving one pair preserves the caches of every other pair', () async {
    final deEn = build();
    await deEn.loadCache();
    await deEn.resolveAsync('du', 0);
    deEn.dispose();

    final deRu = MyMemoryResolver(
      langPair: 'de|ru',
      languageName: 'German',
      cacheFile: File('${tmp.path}/cache.json'),
      fetcher: fetcher,
    );
    await deRu.loadCache();
    await deRu.resolveAsync('Haus', 0);
    deRu.dispose();

    final reloaded = build();
    await reloaded.loadCache();
    expect(reloaded.resolveSync('du', 0), isNotNull, reason: 'de|en kept');
    final reloadedRu = MyMemoryResolver(
      langPair: 'de|ru',
      languageName: 'German',
      cacheFile: File('${tmp.path}/cache.json'),
      fetcher: fetcher,
    );
    await reloadedRu.loadCache();
    expect(reloadedRu.resolveSync('Haus', 0), isNotNull, reason: 'de|ru kept');
    reloadedRu.dispose();
  });

  test(
    'a miss is scoped by target language, not by the exact native pair',
    () async {
      fetcher.handler = (word, pair) => {
        'responseStatus': 200,
        'responseData': {'translatedText': word},
        'matches': [
          {'translation': word, 'quality': 74},
        ],
      };
      // Target German, native English: "strawberry" is not a German word.
      await resolver.resolveAsync('strawberry', 0);
      expect(resolver.isKnownMiss('strawberry', 0), isTrue);

      // Same target, different native (Russian): still a miss, no API call.
      final deRu = MyMemoryResolver(
        langPair: 'de|ru',
        languageName: 'German',
        cacheFile: File('${tmp.path}/cache.json'),
        fetcher: fetcher,
      );
      await deRu.loadCache();
      expect(deRu.isKnownMiss('strawberry', 0), isTrue);
      deRu.dispose();

      // Different target (English): the word must be lookable again.
      final enDe = MyMemoryResolver(
        langPair: 'en|de',
        languageName: 'English',
        cacheFile: File('${tmp.path}/cache.json'),
        fetcher: fetcher,
      );
      await enDe.loadCache();
      expect(enDe.isKnownMiss('strawberry', 0), isFalse);
      expect(fetcher.calls.where((c) => c == 'en|de:strawberry'), isEmpty);
      enDe.dispose();
    },
  );

  test('a tap on punctuation or past the end does nothing', () async {
    expect(resolver.resolveSync('hallo!', 5), isNull);
    expect(await resolver.resolveAsync('hallo!', 99), isNull);
    expect(fetcher.calls, isEmpty);
  });

  group('Japanese API pairs use a lexicon boundary oracle', () {
    MyMemoryResolver japanese({bool gloss = true}) => MyMemoryResolver(
      langPair: 'ja|ru',
      languageName: 'Japanese',
      cacheFile: File('${tmp.path}/cache.json'),
      fetcher: fetcher,
      boundaryEngine: _Oracle(),
      glossLangPair: gloss ? 'en|ru' : null,
    );

    test('the popup covers the headword and the gloss is translated', () async {
      fetcher.handler = (word, pair) => {
        'responseStatus': 200,
        'responseData': {'translatedText': pair == 'en|ru' ? 'очень' : 'шум'},
      };
      final r = japanese();
      await r.loadCache();
      final result = await r.resolveAsync('とてもいい天気ですね', 1);
      expect(fetcher.calls, [
        'en|ru:very',
      ], reason: 'MyMemory ja|ru on an isolated word is unreliable');
      expect(result!.start, 0);
      expect(result.end, 3);
      expect(result.primary.expression, 'とても');
      expect(result.primary.glossTexts, ['очень']);
      r.dispose();
    });

    test('native-language taps make no API call', () async {
      final oracle = _Oracle()..noMatch = true;
      final r = MyMemoryResolver(
        langPair: 'ja|ru',
        languageName: 'Japanese',
        cacheFile: File('${tmp.path}/cache.json'),
        fetcher: fetcher,
        boundaryEngine: oracle,
        glossLangPair: 'en|ru',
      );
      await r.loadCache();
      expect(await r.resolveAsync('Привет, как дела?', 3), isNull);
      expect(fetcher.calls, isEmpty);
      r.dispose();
    });

    test('without a gloss pair it still uses the headword span', () async {
      final r = japanese(gloss: false);
      await r.loadCache();
      await r.resolveAsync('とてもいい天気ですね', 1);
      expect(fetcher.calls, ['ja|ru:とても']);
      r.dispose();
    });

    test('gloss and word caches share the file without colliding', () async {
      fetcher.handler = (word, pair) => {
        'responseStatus': 200,
        'responseData': {'translatedText': pair == 'en|ru' ? 'очень' : 'шум'},
      };
      final r = japanese();
      await r.loadCache();
      await r.resolveAsync('とてもいい天気ですね', 1);
      expect(fetcher.calls, hasLength(1));
      final saved = jsonDecode(
        File('${tmp.path}/cache.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(
        saved['en|ru'],
        isA<Map>().having((m) => m.containsKey('very'), 'gloss key', isTrue),
      );
      expect(
        (saved['ja|ru'] as Map?)?.containsKey('very') ?? false,
        isFalse,
        reason: 'gloss translations must not land in the word bucket',
      );
      r.dispose();
    });
  });
}
