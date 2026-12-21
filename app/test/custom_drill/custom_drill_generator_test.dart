import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

class _FakeClient extends LlmClient {
  _FakeClient(this.replies);
  final List<Object> replies;
  final List<List<Map<String, dynamic>>> calls = [];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    final next = replies[calls.length - 1];
    if (next is Exception) throw next;
    return next as String;
  }
}

void main() {
  group('parseCustomDrillWords', () {
    test('parses clean JSON array', () {
      final words = parseCustomDrillWords(
        '[["水","water","noun"],["走る","to run","verb"]]',
        targetLang: 'ja',
      );
      expect(words.length, 2);
      expect(words[0].word, '水');
      expect(words[0].meaning, 'water');
      expect(words[0].pos, 'noun');
      expect(words[1].pos, 'verb');
    });

    test('tolerates fences, prose, object items and a reading field', () {
      final words = parseCustomDrillWords(
        'Here you go:\n```json\n[{"word":"水","reading":"みず","meaning":"water","pos":"noun"},'
        '["火","ひ","fire","noun"],["走る","to run","verb"]]\n```',
        targetLang: 'ja',
      );
      expect(words.length, 3);
      expect(words[0].reading, 'みず');
      expect(words[1].meaning, 'fire');
      expect(words[1].reading, 'ひ');
      expect(words[2].pos, 'verb');
    });

    test('falls back to pipe lines and drops duplicates/invalid entries', () {
      final words = parseCustomDrillWords(
        'スポーツ | すぽーつ | sport | noun\n'
        'ゲーム | げーむ | game | noun\n'
        'ゲーム | げーむ | game | noun\n'
        'sport | sport | noun\n'
        '1. 走る | to run | verb',
        targetLang: 'ja',
      );
      expect(words.map((w) => w.word), ['スポーツ', 'ゲーム', '走る']);
      expect(words[0].meaning, 'sport');
      expect(words[0].pos, 'noun');
    });

    test('empty/junk replies return no words', () {
      expect(
        parseCustomDrillWords('sorry I cannot help', targetLang: 'ja'),
        isEmpty,
      );
      expect(parseCustomDrillWords('', targetLang: 'ja'), isEmpty);
    });
  });

  group('parseCustomDrillSentences', () {
    test('parses labelled token lines and joins Japanese without spaces', () {
      final sentences = parseCustomDrillSentences(
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
        '1. パン / を / 食べます / 。 ||| I eat bread.\n',
        targetLang: 'ja',
      );
      expect(sentences.length, 2);
      expect(sentences[0].tokens, ['私', 'は', '水', 'を', '飲みます', '。']);
      expect(sentences[0].target, '私は水を飲みます。');
      expect(sentences[0].native, 'I drink water.');
    });

    test('accepts fullwidth separators and rejects malformed/romaji/dupes', () {
      final sentences = parseCustomDrillSentences(
        '水 ／ を ／ 飲む ｜｜｜ I drink water.\n'
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
        'water / o / nomimasu ||| I drink water.\n'
        'broken line without separator\n'
        '水 / 。 ||| water only\n'
        '私 ||| I am\n'
        '私 / は / 水 / を / 飲みます / 。 ||| duplicate\n',
        targetLang: 'ja',
      );
      expect(sentences.length, 2);
      expect(sentences[0].target, '水を飲む');
      expect(sentences[1].target, '私は水を飲みます。');
    });

    test('joins spaced languages with normalized punctuation spacing', () {
      final sentences = parseCustomDrillSentences(
        'I / drink / water / . ||| Я пью воду.\n',
        targetLang: 'en',
      );
      expect(sentences.single.target, 'I drink water.');
      expect(sentences.single.native, 'Я пью воду.');
    });
  });

  group('LlmDrillGenerator', () {
    test('runs both tools and returns ok steps + resource', () async {
      final client = _FakeClient([
        '[["水","water","noun"],["火","fire","noun"],["パン","bread","noun"],["走る","to run","verb"]]',
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
            'パン / を / 食べます / 。 ||| I eat bread.\n',
      ]);
      final updates = <DrillStepUpdate>[];
      final generator = LlmDrillGenerator(client: client);
      final outcome = await generator.generate(
        topic: 'food',
        level: DrillLevel.easy,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
        onUpdate: updates.add,
      );
      expect(outcome.allOk, isTrue);
      expect(outcome.sentencesFailed, isFalse);
      expect(outcome.resource.words.length, 4);
      expect(outcome.resource.sentences.length, 2);
      expect(outcome.resource.source, DrillResourceSource.generated);
      expect(outcome.steps.map((s) => s.id), ['words', 'sentences']);
      expect(updates.map((u) => u.state), [
        DrillGenStepState.running,
        DrillGenStepState.ok,
        DrillGenStepState.running,
        DrillGenStepState.ok,
      ]);
      expect(client.calls.length, 2);
      final wordSystem = client.calls[0].first['content'] as String;
      final sentenceSystem = client.calls[1].first['content'] as String;
      expect(wordSystem, contains('Japanese'));
      expect(wordSystem, contains('food'));
      expect(wordSystem, contains('kana and kanji only'));
      expect(sentenceSystem, contains('水、火、パン、走る'));
      expect(sentenceSystem, contains('Rules for Japanese tokens'));
    });

    test('retries only the failed word tool', () async {
      final client = _FakeClient([
        'not json at all',
        '[["水","water","noun"],["火","fire","noun"],["パン","bread","noun"],["走る","to run","verb"]]',
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
            'パン / を / 食べます / 。 ||| I eat bread.\n',
      ]);
      final outcome = await LlmDrillGenerator(client: client).generate(
        topic: 'food',
        level: DrillLevel.easy,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(outcome.allOk, isTrue);
      expect(client.calls.length, 3);
    });

    test(
      'keeps word list when sentences fail and marks that step failed',
      () async {
        final client = _FakeClient([
          '[["水","water","noun"],["火","fire","noun"],["パン","bread","noun"],["走る","to run","verb"]]',
          'garbage reply',
          'still garbage',
          'no separator here',
        ]);
        final outcome = await LlmDrillGenerator(client: client).generate(
          topic: 'food',
          level: DrillLevel.easy,
          pair: const LanguagePair(target: 'ja', native_: 'en'),
        );
        expect(outcome.allOk, isFalse);
        expect(outcome.sentencesFailed, isTrue);
        expect(outcome.failedStep?.id, 'sentences');
        expect(outcome.resource.words.length, 4);
        expect(outcome.resource.sentences, isEmpty);
      },
    );

    test('throws clearly when the word tool fails after retries', () async {
      final client = _FakeClient(['junk', 'junk', 'junk']);
      final updates = <DrillStepUpdate>[];
      await expectLater(
        LlmDrillGenerator(client: client).generate(
          topic: 'food',
          level: DrillLevel.easy,
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          onUpdate: updates.add,
        ),
        throwsA(
          isA<DrillGenerationException>().having(
            (e) => e.part,
            'part',
            'words',
          ),
        ),
      );
      expect(updates.last.state, DrillGenStepState.failed);
    });

    test(
      'generateFromWords uses only the sentence tool with card contexts',
      () async {
        final client = _FakeClient([
          '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
              'パン / を / 食べます / 。 ||| I eat bread.\n',
        ]);
        final words = const [
          DrillWord(word: '水', meaning: 'water', pos: 'noun'),
          DrillWord(word: 'パン', meaning: 'bread', pos: 'noun'),
          DrillWord(word: '食べる', meaning: 'to eat', pos: 'verb'),
          DrillWord(word: '飲む', meaning: 'to drink', pos: 'verb'),
        ];
        final outcome = await LlmDrillGenerator(client: client)
            .generateFromWords(
              topic: 'Your cards',
              level: DrillLevel.easy,
              pair: const LanguagePair(target: 'ja', native_: 'en'),
              words: words,
              contextSentences: const ['今日は水を飲みました。'],
            );
        expect(client.calls.length, 1);
        final system = client.calls.single.first['content'] as String;
        expect(system, contains('今日は水を飲みました。'));
        expect(system, contains('水、パン、食べる、飲む'));
        expect(outcome.allOk, isTrue);
        expect(outcome.resource.source, DrillResourceSource.cards);
        expect(outcome.resource.words.length, 4);
        expect(outcome.resource.sentences.length, 2);
      },
    );

    test(
      'generateFromWords keeps words when sentence generation fails',
      () async {
        final client = _FakeClient(['bad', 'bad', 'bad']);
        final outcome = await LlmDrillGenerator(client: client)
            .generateFromWords(
              topic: 'Your cards',
              level: DrillLevel.easy,
              pair: const LanguagePair(target: 'ja', native_: 'en'),
              words: const [
                DrillWord(word: '水', meaning: 'water', pos: 'noun'),
              ],
            );
        expect(outcome.allOk, isFalse);
        expect(outcome.sentencesFailed, isTrue);
        expect(outcome.resource.source, DrillResourceSource.cards);
        expect(outcome.resource.words.single.word, '水');
        expect(outcome.resource.sentences, isEmpty);
      },
    );
  });
}
