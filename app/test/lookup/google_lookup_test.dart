// The Google translation backend: one call per distinct word, instant card,
// negative caching for misses, no network for repeats, and a Yomitan boundary
// oracle for Japanese. The parser is tested separately against real response
// shapes, including the mixed-type `dt=bd` arrays.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/boundary_oracle.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/google_lookup.dart';
import 'package:kotoba/src/features/lookup/google_translation.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

class _FakeFetcher implements GoogleFetcher {
  final calls = <String>[];
  GoogleTranslation Function(String word, String pair)? handler;

  @override
  Future<GoogleTranslation> fetch(String word, String langPair) async {
    calls.add('$langPair:$word');
    if (handler != null) return handler!(word, langPair);
    return const GoogleTranslation(
      primary: 'you',
      alternatives: ['you too'],
      partOfSpeech: 'pronoun',
    );
  }
}

/// Stands in for LookupEngine without a 600 MB dictionary.
class _Oracle implements WordBoundaryOracle {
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
  late GoogleLookupResolver resolver;

  GoogleLookupResolver build() => GoogleLookupResolver(
    langPair: 'de|en',
    languageName: 'German',
    cacheFile: File('${tmp.path}/cache.json'),
    fetcher: fetcher,
  );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('google_lookup');
    fetcher = _FakeFetcher();
    resolver = build();
    await resolver.loadCache();
  });

  tearDown(() async {
    resolver.dispose();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('Google response parsing', () {
    test('dt=t segments are joined; dt=bd adds distinct senses', () {
      final decoded = jsonDecode(
        '[ [["DU", "du", null, null, 10], ["das", "das", null, null, 3]], '
        ' [["pronoun", ["you", "thou"], [["you", []]]], '
        '   ["article", ["the", "you"], []]] ]',
      );
      final r = parseGoogleTranslation(decoded);
      expect(r.primary, 'DUdas');
      expect(r.alternatives, ['you', 'thou', 'the']);
      expect(r.partOfSpeech, 'pronoun');
    });

    test('HTML entities are decoded and markup-free', () {
      final decoded = jsonDecode(
        '[ [["Tom &amp; Jerry &lt;3", "x", null, null, 3]] ]',
      );
      expect(parseGoogleTranslation(decoded).primary, 'Tom & Jerry <3');
    });

    test('empty or non-list responses are rejected', () {
      expect(
        () => parseGoogleTranslation('nope'),
        throwsA(isA<FormatException>()),
      );
      expect(() => parseGoogleTranslation([]), throwsA(isA<FormatException>()));
      expect(
        () => parseGoogleTranslation([[]]),
        throwsA(isA<FormatException>()),
      );
    });

    test('Chrome endpoint flat array: first value is primary', () {
      final r = parseChromeTranslation(jsonDecode('["Hallo","Guten Tag"]'));
      expect(r.primary, 'Hallo');
      expect(r.alternatives, ['Guten Tag']);
      expect(r.partOfSpeech, isNull);
    });

    test('Chrome endpoint decodes entities and drops blanks', () {
      final r = parseChromeTranslation(
          jsonDecode('["Tom &amp; Jerry","  ",""]'));
      expect(r.primary, 'Tom & Jerry');
      expect(r.alternatives, isEmpty);
    });

    test('Chrome endpoint rejects empty and non-list responses', () {
      expect(() => parseChromeTranslation('nope'),
          throwsA(isA<FormatException>()));
      expect(() => parseChromeTranslation([]),
          throwsA(isA<FormatException>()));
      expect(() => parseChromeTranslation(['  ']),
          throwsA(isA<FormatException>()));
    });

    test('all 31 pair codes pass through the language map unchanged', () {
      for (final code in kGoogleLanguageCodes.keys) {
        expect(googleLanguageCode(code), code);
      }
      expect(googleLanguageCode('zz'), 'zz');
    });
  });

  group('the resolver', () {
    test('a cold tap needs loading, then becomes a real definition', () async {
      expect(resolver.showsLoadingCard, isTrue);
      expect(resolver.resolveSync('Hast du das?', 5), isNull);
      expect(resolver.isKnownMiss('Hast du das?', 5), isFalse);

      final result = await resolver.resolveAsync('Hast du das?', 5);
      expect(result!.presentation, LookupCardPresentation.definition);
      expect(result.primary.expression, 'du');
      expect(result.primary.glossTexts, ['pronoun:', 'you', 'you too']);
      expect(result.primary.definitionTags, 'pronoun');
      expect(result.start, 5);
      expect(result.end, 7);
      expect(fetcher.calls, ['de|en:du']);

      // The POS survives the cache round trip, so an offline repeat is identical.
      expect(resolver.resolveSync('du', 0)!.primary.glossTexts, [
        'pronoun:',
        'you',
        'you too',
      ]);
      expect(fetcher.calls, hasLength(1));
    });

    test('words are limited to five distinct senses', () async {
      fetcher.handler = (word, pair) => GoogleTranslation(
        primary: word,
        alternatives: ['a', 'b', 'b', 'c', 'd', 'e'],
      );
      final result = await resolver.resolveAsync('Haus', 0);
      // The echoed query is dropped, so the five senses come from `bd`.
      expect(result!.primary.glossTexts, ['a', 'b', 'c', 'd', 'e']);
    });

    test('an echo is cached as a target-scoped miss', () async {
      fetcher.handler = (word, pair) => GoogleTranslation(primary: word);
      await resolver.resolveAsync('xyzzyq', 0);
      expect(resolver.isKnownMiss('xyzzyq', 0), isTrue);

      final deRu = GoogleLookupResolver(
        langPair: 'de|ru',
        languageName: 'German',
        cacheFile: File('${tmp.path}/cache.json'),
        fetcher: fetcher,
      );
      await deRu.loadCache();
      expect(deRu.isKnownMiss('xyzzyq', 0), isTrue);
      deRu.dispose();

      final enDe = GoogleLookupResolver(
        langPair: 'en|de',
        languageName: 'English',
        cacheFile: File('${tmp.path}/cache.json'),
        fetcher: fetcher,
      );
      await enDe.loadCache();
      expect(enDe.isKnownMiss('xyzzyq', 0), isFalse);
      enDe.dispose();
    });

    test('saving one pair preserves the caches of every other pair', () async {
      await resolver.resolveAsync('du', 0);
      final deRu = GoogleLookupResolver(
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
      expect(reloaded.resolveSync('du', 0), isNotNull);
      reloaded.dispose();
    });

    test('a tap on punctuation or past the end does nothing', () async {
      expect(resolver.resolveSync('hallo!', 5), isNull);
      expect(await resolver.resolveAsync('hallo!', 99), isNull);
      expect(fetcher.calls, isEmpty);
    });
  });

  group('curated grammar seeds', () {
    test('the seed file format parses and skips malformed rows', () {
      final seeds = parseTranslationSeed(
        jsonDecode(
          '{"words":{"は":{"pos":"particle","translations":["тема; частица"]},'
          '"が":{"translations":["подлежащее"]},'
          '"bad":{"translations":[]},"alsoBad":"nope"}}',
        ),
      );
      expect(seeds.keys, {'は', 'が'});
      expect(seeds['は']!.pos, 'particle');
      expect(seeds['は']!.translations, ['тема; частица']);
    });

    test(
      'seeding fills gaps but never overwrites an existing answer',
      () async {
        await resolver.resolveAsync('du', 0);
        final before = resolver.resolveSync('du', 0)!.primary.glossTexts;
        final added = await resolver.seedTranslations({
          'du': const TranslationSeed(['OVERWRITE']),
          'was': const TranslationSeed([
            'what; interrogative pronoun',
          ], pos: 'pronoun'),
        });
        expect(added, 1);
        expect(resolver.resolveSync('du', 0)!.primary.glossTexts, before);

        final was = resolver.resolveSync('was', 0);
        expect(was, isNotNull);
        expect(was!.primary.glossTexts, [
          'pronoun:',
          'what; interrogative pronoun',
        ]);
      },
    );
  });

  group('Japanese boundary oracle', () {
    GoogleLookupResolver japanese({WordBoundaryOracle? oracle}) =>
        GoogleLookupResolver(
          langPair: 'ja|ru',
          languageName: 'Japanese',
          cacheFile: File('${tmp.path}/cache.json'),
          fetcher: fetcher,
          boundaryEngine: oracle ?? _Oracle(),
        );

    test(
      'the popup covers the headword and the pair direction is used',
      () async {
        final r = japanese();
        await r.loadCache();
        final result = await r.resolveAsync('とてもいい天気ですね', 1);
        expect(fetcher.calls, ['ja|ru:とても']);
        expect(result!.start, 0);
        expect(result.end, 3);
        expect(result.primary.expression, 'とても');
        r.dispose();
      },
    );

    test('native-language taps make no API call', () async {
      final r = japanese(oracle: _Oracle()..noMatch = true);
      await r.loadCache();
      expect(await r.resolveAsync('Привет, как дела?', 3), isNull);
      expect(fetcher.calls, isEmpty);
      r.dispose();
    });
  });
}
