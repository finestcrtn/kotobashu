// The local-LLM lookup backend: instant spinner, context-scoped cache,
// negative results, curated seeds, Yomitan boundaries and no cross-contamination
// with the Google cache.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/lookup_reply.dart';
import 'package:kotoba/src/features/lookup/boundary_oracle.dart';
import 'package:kotoba/src/features/lookup/llm_lookup.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

class _Oracle implements WordBoundaryOracle {
  _Oracle({this.noMatch = false});
  bool noMatch;

  @override
  LookupResult? resolve(String text, int tapIndex) {
    if (noMatch) return null;
    return LookupResult(
      source: '食べる',
      start: 0,
      end: 3,
      entries: const [],
    );
  }
}

void main() {
  late Directory tmp;
  late List<String> calls;
  late WordLookupCall lookup;
  late LlmLookupResolver resolver;

  LlmLookupResolver build({WordBoundaryOracle? oracle, WordLookupCall? fn}) =>
      LlmLookupResolver(
        langPair: 'ja|ru',
        languageName: 'Japanese',
        cacheFile: File('${tmp.path}/llm.json'),
        boundaryEngine: oracle,
        lookup: fn ?? lookup,
      );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('llm_lookup');
    calls = [];
    lookup = (word, sentence) async {
      calls.add('$word|$sentence');
      return const WordLookupAnswer(
        meaning: 'eat',
        pos: 'verb',
        alternatives: ['to eat'],
      );
    };
    resolver = build();
    await resolver.loadCache();
  });

  tearDown(() async {
    resolver.dispose();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('a cold tap shows a spinner then a card with POS and senses', () async {
    const sentence = '彼はりんごを食べる。';
    expect(resolver.showsLoadingCard, isTrue);
    expect(resolver.resolveSync(sentence, 8), isNull);
    expect(resolver.tappedAt(sentence, 8), isNotNull);

    final result = await resolver.resolveAsync(sentence, 8);
    expect(result, isNotNull);
    expect(result!.presentation, LookupCardPresentation.definition);
    expect(result.primary.expression, isNotEmpty);
    expect(result.primary.glossTexts, ['verb:', 'eat', 'to eat']);
    expect(result.primary.dictionary, 'Local LLM');
    expect(calls, hasLength(1));
  });

  test('a repeat tap in the same sentence is instant and offline', () async {
    const sentence = '彼はりんごを食べる。';
    await resolver.resolveAsync(sentence, 8);
    final cached = resolver.resolveSync(sentence, 8);
    expect(cached, isNotNull);
    expect(cached!.primary.glossTexts, contains('eat'));
    expect(calls, hasLength(1));
  });

  test('the same word in a different sentence gets a fresh context call',
      () async {
    await resolver.resolveAsync('彼はりんごを食べる。', 8);
    await resolver.resolveAsync('昨日は何を食べた？', 6);
    expect(calls, hasLength(2));
  });

  test('a native tap is silent and cached as a miss', () async {
    late WordLookupAnswer? answer;
    final r = build(
      fn: (word, sentence) async {
        answer = null;
        return null;
      },
    );
    await r.loadCache();
    expect(await r.resolveAsync('This is Russian text', 5), isNull);
    expect(answer, isNull);
    expect(r.isKnownMiss('This is Russian text', 5), isTrue);
    // The second tap does not call the model again.
    expect(await r.resolveAsync('This is Russian text', 5), isNull);
  });

  test('a cancelled lookup is never cached as a miss', () async {
    final r = build(
      fn: (word, sentence) async => throw LookupCancelled(),
    );
    await r.loadCache();
    expect(await r.resolveAsync(' cancelled word ', 2), isNull);
    expect(r.isKnownMiss(' cancelled word ', 2), isFalse);
  });

  test('the Japanese oracle supplies both the query and the highlight span',
      () async {
    final r = build(oracle: _Oracle());
    await r.loadCache();
    const sentence = '彼は卵を食べる。';
    final pending = r.tappedAt(sentence, 5);
    expect(pending!.word, '食べる');
    final result = await r.resolveAsync(sentence, 5);
    expect(result!.source, '食べる');
    expect(result.start, 0);
    expect(result.end, 3);
    expect(calls.single, startsWith('食べる|'));
  });

  test('a native-language tap never sends a headword to the oracle', () async {
    final oracle = _Oracle(noMatch: true);
    final r = build(oracle: oracle);
    await r.loadCache();
    expect(await r.resolveAsync('это русский текст', 2), isNull);
    expect(calls, isEmpty);
  });

  test('curated seeds answer in any sentence without a model call', () async {
    final r = LlmLookupResolver(
      langPair: 'es|en',
      languageName: 'Spanish',
      cacheFile: File('${tmp.path}/llm-es.json'),
      lookup: lookup,
    );
    await r.loadCache();
    final added = await r.seedTranslations({
      'banco': ['bank; a financial institution'],
    });
    expect(added, 1);
    const sentence = 'El banco está cerrado.';
    final hit = r.resolveSync(sentence, 3);
    expect(hit, isNotNull);
    expect(hit!.primary.glossTexts, contains('bank; a financial institution'));
    expect(calls, isEmpty);
  });

  test('a hiragana reading becomes furigana for kanji, not for kana words',
      () async {
    final r = build(
      fn: (word, sentence) async => WordLookupAnswer(
        meaning: 'eat',
        reading: 'たべる',
      ),
    );
    await r.loadCache();
    final kanji = await r.resolveAsync('食べる', 0);
    expect(kanji!.primary.reading, 'たべる');

    final kana = LlmLookupResolver(
      langPair: 'ja|ru',
      languageName: 'Japanese',
      cacheFile: File('${tmp.path}/llm-kana.json'),
      lookup: (word, sentence) async => const WordLookupAnswer(
        meaning: 'very',
        reading: 'とても',
      ),
    );
    await kana.loadCache();
    final plain = await kana.resolveAsync('とても', 0);
    expect(plain!.primary.reading, '');

    final nonJapanese = LlmLookupResolver(
      langPair: 'es|en',
      languageName: 'Spanish',
      cacheFile: File('${tmp.path}/llm-es2.json'),
      lookup: (word, sentence) async => const WordLookupAnswer(
        meaning: 'bank',
        reading: 'banco',
      ),
    );
    await nonJapanese.loadCache();
    final other = await nonJapanese.resolveAsync('banco', 0);
    expect(other!.primary.reading, '');
  });

  test('the cache file is separate from the Google cache format', () async {
    await resolver.resolveAsync('test sentence', 0);
    final decoded = jsonDecode(
      await File('${tmp.path}/llm.json').readAsString(),
    ) as Map<String, dynamic>;
    expect(decoded.containsKey('ja|ru'), isTrue);
    expect(File('${tmp.path}/translation_cache.json').existsSync(), isFalse);
  });
}
