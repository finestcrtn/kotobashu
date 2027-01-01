import 'dart:math';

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
    final index = calls.length - 1;
    if (index >= replies.length) return '';
    final next = replies[index];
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

    test('rejects romaji/reading used as translation', () {
      final words = parseCustomDrillWords(
        '[["家族","かぞく","kazoku","noun"],'
        '["家族","かぞく","family","noun"],'
        '["祖母","そぼ","grandmother","noun"],'
        '["弟","おとうと","otouto","noun"],'
        '["親","おや","おや","noun"]]',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(words.map((w) => w.word), ['家族', '祖母']);
      expect(words.first.meaning, 'family');
      expect(words.first.reading, 'かぞく');
    });

    test('reads 4-field arrays and clears a non-kana reading', () {
      final words = parseCustomDrillWords(
        '[["水","mizu","water","noun"],["火","ひ","fire","noun"]]',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(words.length, 2);
      expect(words[0].reading, '', reason: 'Latin reading is not kana');
      expect(words[0].meaning, 'water');
      expect(words[1].reading, 'ひ');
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

  group('parseCustomDrillDialogue / story / conjugations', () {
    test('parses speaker-labelled dialogue and alternates missing labels', () {
      final dialogue = parseCustomDrillDialogue(
        'A: 毎日 / 、 / 何時に / 起きます / か / 。 ||| What time do you get up every day?\n'
        'B: 六時 / に / 起きます / 。 ||| I get up at six.\n'
        '水 / を / 飲みます / 。 ||| I drink water.\n'
        'broken line\n'
        'a / b ||| water / romaji?',
        targetLang: 'ja',
      );
      expect(dialogue, isNotNull);
      expect(dialogue!.lines.length, 3);
      expect(dialogue.lines[0].speaker, 'A');
      expect(dialogue.lines[1].speaker, 'B');
      expect(dialogue.lines[2].speaker, 'A');
      expect(dialogue.lines[1].target, '六時に起きます。');
      expect(dialogue.lines[1].native, 'I get up at six.');
      expect(
        parseCustomDrillDialogue('A: 水 ||| water', targetLang: 'ja'),
        isNull,
      );
    });

    test('parses story lines and needs at least two', () {
      final story = parseCustomDrillStory(
        '今朝 / 、 / 水 / を / 飲みました / 。 ||| This morning, I drank water.\n'
        'パン / を / 食べました / 。 ||| I ate bread.\n',
        targetLang: 'ja',
      );
      expect(story, isNotNull);
      expect(story!.lines.length, 2);
      expect(
        parseCustomDrillStory(
          '水 / を / 飲みます / 。 ||| I drink water.',
          targetLang: 'ja',
        ),
        isNull,
      );
    });

    test('parses verb conjugations and drops invalid entries', () {
      const verbs = [
        DrillWord(word: '食べる', meaning: 'to eat', pos: 'verb'),
        DrillWord(word: '起きる', meaning: 'to get up', pos: 'verb'),
      ];
      final items = parseCustomDrillConjugations(
        '```json\n[\n'
        '["食べる","食べます","polite present","to eat"],\n'
        '["起きる","起きる","polite present","to get up"],\n'
        '["走る","走ります","polite present","to run"],\n'
        '["食べる","tabemasu","polite present","to eat"],\n'
        '["食べる","食べる","polite present","to eat"]\n'
        ']\n```',
        verbs: verbs,
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(items.length, 1);
      expect(items.single.word, '食べる');
      expect(items.single.form, '食べます');
      expect(items.single.label, 'polite present');
      expect(items.single.reading, '');
    });
  });

  group('non-Japanese pair parsing', () {
    test('parses flat, unquoted and bracket-row word replies', () {
      final flat = parseCustomDrillWords(
        '["My mother", "май мор", "Моя мать", "noun", '
        '"Father", "фазер", "Отец", "noun"]',
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(flat.map((w) => w.word), ['My mother', 'Father']);
      expect(flat.first.meaning, 'Моя мать');
      expect(flat.first.reading, '');

      final unquoted = parseCustomDrillWords(
        '[ ["Mutter", "MOO-ter", "Mother", noun], '
        '["Bruder", "BROO-der", "Brother", noun] ]',
        targetLang: 'de',
        nativeLang: 'en',
      );
      expect(unquoted.map((w) => w.word), ['Mutter', 'Bruder']);

      final brackets = parseCustomDrillWords(
        '[Die Mutter, di-ter, noun, The mother] '
        '[mein Bruder, main broo-der, noun, my brother]',
        targetLang: 'de',
        nativeLang: 'en',
      );
      expect(brackets.map((w) => w.word), ['Die Mutter', 'mein Bruder']);
      expect(brackets.first.meaning, 'The mother');
      expect(brackets.first.pos, 'noun');
    });

    test('plain spaced sentences become word tokens and validate script', () {
      final sentences = parseCustomDrillSentences(
        "My mother cooks dinner. ||| Моя мама готовит ужин.\n"
        "She always smiles / when we are together ||| Она всегда улыбается / когда мы вместе",
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(sentences.length, 2);
      expect(sentences.first.tokens, ['My', 'mother', 'cooks', 'dinner.']);
      expect(sentences.last.tokens, [
        'She',
        'always',
        'smiles',
        'when',
        'we',
        'are',
        'together',
      ]);
      expect(sentences.last.native, 'Она всегда улыбается когда мы вместе');
      // Wrong target script / wrong native script are rejected.
      expect(
        parseCustomDrillSentences(
          'Моя мама готовит ужин. ||| My mother cooks dinner.',
          targetLang: 'en',
          nativeLang: 'ru',
        ),
        isEmpty,
      );
    });

    test('dialogue accepts plain lines without slash token markers', () {
      final dialogue = parseCustomDrillDialogue(
        'A: What is your family like? ||| Какая у тебя семья?\n'
        'B: My mother always smiles. ||| Моя мама всегда улыбается.',
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(dialogue, isNotNull);
      expect(dialogue!.lines.length, 2);
      expect(dialogue.lines.first.tokens, [
        'What',
        'is',
        'your',
        'family',
        'like?',
      ]);
      expect(dialogue.lines.last.native, 'Моя мама всегда улыбается.');
    });

    test('plain-text word lines parse and reject mixed-script meanings', () {
      final jp = parseCustomDrillWords(
        '試合 | しあい | match (noun)\n選手 | せんしゅ | player',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(jp.map((w) => w.word), ['試合', '選手']);
      expect(jp.first.meaning, 'match');
      expect(jp.first.pos, 'noun');
      expect(jp.first.reading, 'しあい');
      expect(jp.last.meaning, 'player');

      final en = parseCustomDrillWords(
        'Athlete | спортсмен | noun\n'
        'Coach | тренер (noun)\n'
        'Winning team | побе winning команда | noun',
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(en.map((w) => w.word), ['Athlete', 'Coach']);
      expect(en.first.meaning, 'спортсмен');
      expect(en.last.meaning, 'тренер');
      expect(en.last.pos, 'noun');
    });

    test('separator pipes never leak into parsed sentences or words', () {
      final sentences = parseCustomDrillSentences(
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water. ||\n'
        'I / drink / water. || I drink water.',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(sentences, isNotEmpty);
      expect(sentences.first.native, 'I drink water.');
      expect(sentences.first.target.contains('|'), isFalse);
      expect(sentences.first.tokens.any((t) => t.contains('|')), isFalse);
      final enSentence = parseCustomDrillSentences(
        'I / drink / water. || Я пью воду. ||',
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(enSentence, isNotEmpty);
      expect(enSentence.single.target, 'I drink water.');
      expect(enSentence.single.native, 'Я пью воду.');
      expect(enSentence.single.native.contains('|'), isFalse);

      final enWords = parseCustomDrillWords(
        'Athlete | спортсмен | noun ||\n',
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(enWords.single.meaning, 'спортсмен');
      expect(enWords.single.meaning.contains('|'), isFalse);
    });

    test('conjugation parses bracket rows with unquoted fields', () {
      const verbs = [
        DrillWord(word: 'leggere', meaning: 'to read', pos: 'verb'),
      ];
      final items = parseCustomDrillConjugations(
        '[["leggere", leggo, present tense, I read]]',
        verbs: verbs,
        targetLang: 'it',
        nativeLang: 'en',
      );
      expect(items.length, 1);
      expect(items.single.form, 'leggo');
      expect(items.single.label, 'present tense');
    });
  });

  group('LlmDrillGenerator', () {
    test('runs both tools and returns ok steps + resource', () async {
      final client = _FakeClient([
        '[["水","water","noun"],["火","fire","noun"],["パン","bread","noun"],["走る","to run","verb"]]',
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
            'パン / を / 食べます / 。 ||| I eat bread.\n',
        'A: 水 / を / 飲みます / か / 。 ||| Do you drink water?\n'
            'B: はい / 、 / 水 / を / 飲みます / 。 ||| Yes, I drink water.\n',
        '朝 / 、 / 水 / を / 飲みます / 。 ||| In the morning, I drink water.\n'
            '火 / を / 見ます / 。 ||| I look at the fire.\n',
        '[["走る","走ります","polite present","to run"]]',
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
      expect(outcome.resource.dialogues.single.lines.length, 2);
      expect(outcome.resource.dialogues.single.lines.first.speaker, 'A');
      expect(outcome.resource.dialogues.single.lines.last.speaker, 'B');
      expect(outcome.resource.stories.single.lines.length, 2);
      expect(outcome.resource.conjugations.single.form, '走ります');
      expect(outcome.resource.source, DrillResourceSource.generated);
      expect(outcome.steps.map((s) => s.id), [
        'words',
        'sentences',
        'dialogue',
        'story',
        'conjugations',
      ]);
      expect(updates.map((u) => u.state), [
        DrillGenStepState.running,
        DrillGenStepState.ok,
        DrillGenStepState.running,
        DrillGenStepState.ok,
        DrillGenStepState.running,
        DrillGenStepState.ok,
        DrillGenStepState.running,
        DrillGenStepState.ok,
        DrillGenStepState.running,
        DrillGenStepState.ok,
      ]);
      expect(client.calls.length, 5);
      final wordSystem = client.calls[0].first['content'] as String;
      final sentenceSystem = client.calls[1].first['content'] as String;
      final dialogueSystem = client.calls[2].first['content'] as String;
      final storySystem = client.calls[3].first['content'] as String;
      final conjSystem = client.calls[4].first['content'] as String;
      expect(wordSystem, contains('Japanese'));
      expect(wordSystem, contains('food'));
      expect(wordSystem, contains('kana and kanji only'));
      expect(sentenceSystem, contains('水、火、パン、走る'));
      expect(sentenceSystem, contains('Rules for Japanese sentences'));
      expect(dialogueSystem, contains('conversation'));
      expect(dialogueSystem, contains('Rules for Japanese sentences'));
      expect(storySystem, contains('story'));
      expect(storySystem, contains('Rules for Japanese sentences'));
      expect(conjSystem, contains('走る'));
      expect(conjSystem, contains('kana and kanji only'));
      expect(conjSystem, contains('食べます'));
    });

    test('retries only the failed word tool', () async {
      final client = _FakeClient([
        'not json at all',
        '[["水","water","noun"],["火","fire","noun"],["パン","bread","noun"],["走る","to run","verb"]]',
        '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
            'パン / を / 食べます / 。 ||| I eat bread.\n',
        'A: 水 / を / 飲みます / か / 。 ||| Do you drink water?\n'
            'B: はい / 、 / 水 / を / 飲みます / 。 ||| Yes, I drink water.\n',
        '朝 / 、 / 水 / を / 飲みます / 。 ||| In the morning, I drink water.\n'
            '火 / を / 見ます / 。 ||| I look at the fire.\n',
        '[["走る","走ります","polite present","to run"]]',
      ]);
      final outcome = await LlmDrillGenerator(client: client).generate(
        topic: 'food',
        level: DrillLevel.easy,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(outcome.allOk, isTrue);
      expect(client.calls.length, 6);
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
      'generateFromWords uses sentence + extra tools with card contexts',
      () async {
        final client = _FakeClient([
          '私 / は / 水 / を / 飲みます / 。 ||| I drink water.\n'
              'パン / を / 食べます / 。 ||| I eat bread.\n',
          'A: 水 / を / 飲みます / か / 。 ||| Do you drink water?\n'
              'B: はい / 、 / 水 / を / 飲みます / 。 ||| Yes, I drink water.\n',
          '朝 / 、 / 水 / を / 飲みます / 。 ||| In the morning, I drink water.\n'
              '火 / を / 見ます / 。 ||| I look at the fire.\n',
          '[["食べる","食べます","polite present","to eat"],'
              '["飲む","飲みます","polite present","to drink"]]',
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
        expect(client.calls.length, 4);
        final system = client.calls.first.first['content'] as String;
        expect(system, contains('今日は水を飲みました。'));
        expect(system, contains('水、パン、食べる、飲む'));
        expect(outcome.allOk, isTrue);
        expect(outcome.resource.source, DrillResourceSource.cards);
        expect(outcome.resource.words.length, 4);
        expect(outcome.resource.sentences.length, 2);
        expect(outcome.resource.dialogues, isNotEmpty);
        expect(outcome.resource.stories, isNotEmpty);
        expect(outcome.resource.conjugations.length, 2);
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

    test(
      'generateNextRound mixes half old with new words and fresh sentences',
      () async {
        final client = _FakeClient([
          '[["声優","せいゆう","voice actor","noun"],'
              '["作画","さくが","animation drawing","noun"],'
              '["考察","こうさつ","analysis","noun"]]',
          '新 / 声優 / は / 有名 / です / 。 ||| The new voice actor is famous.\n'
              'この / 作画 / は / きれい / です / 。 ||| This animation drawing is beautiful.\n'
              'アニメ / を / 見ます / 。 ||| I watch anime.\n'
              '考察 / を / 読みます / 。 ||| I read the analysis.\n',
          'A: 新 / 声優 / は / 有名 / です / か / 。 ||| Is the new voice actor famous?\n'
              'B: はい / 、 / とても / 有名 / です / 。 ||| Yes, very famous.\n',
          '昨日 / 、 / 新 / 声優 / の / 話 / を / 読みました / 。 ||| Yesterday, I read a story about the new voice actor.\n'
              'この / 作画 / は / とても / きれい / でした / 。 ||| This animation drawing was very beautiful.\n',
          '[["見る","見ます","polite present","to watch"]]',
        ]);
        final previous = const [
          DrillWord(word: 'アニメ', meaning: 'anime', pos: 'noun'),
          DrillWord(word: '主人公', meaning: 'protagonist', pos: 'noun'),
          DrillWord(word: '最新話', meaning: 'latest episode', pos: 'noun'),
          DrillWord(word: '好き', meaning: 'like', pos: 'adjective'),
          DrillWord(word: '見る', meaning: 'to watch', pos: 'verb'),
          DrillWord(word: '話', meaning: 'story', pos: 'noun'),
        ];
        final generator = LlmDrillGenerator(client: client);
        final outcome = await generator.generateNextRound(
          topic: 'anime',
          level: DrillLevel.easy,
          pair: const LanguagePair(target: 'ja', native_: 'en'),
          previousWords: previous,
          avoidWords: const ['アニメ', '主人公', '最新話', '好き', '見る', '話'],
          avoidSentences: const ['アニメを見ます。'],
          round: 2,
        );
        expect(client.calls.length, inInclusiveRange(4, 5));
        final wordPrompt = client.calls[0].first['content'] as String;
        expect(wordPrompt, contains('Do not repeat these words'));
        expect(wordPrompt, contains('アニメ'));
        final sentencePrompt = client.calls[1].first['content'] as String;
        expect(
          sentencePrompt,
          contains('Do not reuse these earlier sentences'),
        );
        expect(outcome.allOk, isTrue);
        expect(outcome.resource.round, 2);
        expect(outcome.resource.completed, isFalse);
        expect(outcome.resource.dialogues, isNotEmpty);
        expect(outcome.resource.stories, isNotEmpty);
        expect(outcome.resource.words.length, 6);
        final words = outcome.resource.words.map((w) => w.word).toSet();
        expect(words, containsAll(['声優', '作画', '考察']));
        expect(
          words.intersection(previous.map((w) => w.word).toSet()).length,
          3,
        );
        expect(
          outcome.resource.sentences.any((s) => s.target == 'アニメを見ます。'),
          isFalse,
        );
        expect(outcome.resource.sentences.length, 3);
      },
    );
  });

  group('Course generation', () {
    test('parses course subtopics and drops duplicates/topic', () {
      final parsed = parseCustomDrillCourseTopics(
        '["Family members", "family", "Home life", "Family members", ""]',
        topic: 'family',
        limit: 4,
      );
      expect(parsed, ['Family members', 'Home life']);
      expect(parseCustomDrillCourseTopics('garbage', topic: 'family'), isEmpty);
    });

    test('plans subtopics and mixes ~50% of previous lesson words', () async {
      final client = _FakeClient([
        '["Relatives", "Holidays"]',
        '[["母","はは","mother","noun"],["兄","あに","older brother","noun"],'
            '["笑う","わらう","to laugh","verb"],["庭","にわ","garden","noun"]]',
        '母 / は / 庭 / で / 笑います / 。 ||| Mother laughs in the garden.\n'
            '兄 / も / 笑います / 。 ||| Brother laughs too.\n',
        'A: 母 / は / 元気 / です / か / 。 ||| Is mother well?\n'
            'B: はい / 、 / 庭 / に / います / 。 ||| Yes, she is in the garden.\n',
        '朝 / 、 / 母 / が / 笑います / 。 ||| In the morning, mother laughs.\n'
            '兄 / と / 庭 / に / います / 。 ||| I am in the garden with my brother.\n',
        '[["笑う","笑います","polite present","to laugh"]]',
        '[["弟","おとうと","younger brother","noun"],'
            '["手伝う","てつだう","to help","verb"]]',
        '弟 / が / 手伝います / 。 ||| Younger brother helps.\n'
            '母 / と / 兄 / が / 笑います / 。 ||| Mother and older brother laugh.\n',
        'A: 弟 / は / 手伝います / か / 。 ||| Does younger brother help?\n'
            'B: はい / 、 / 母 / を / 手伝います / 。 ||| Yes, he helps mother.\n',
        '夕方 / 、 / 弟 / が / 手伝います / 。 ||| In the evening, younger brother helps.\n'
            'みんな / で / 笑います / 。 ||| Everyone laughs.\n',
        '[["手伝う","手伝います","polite present","to help"]]',
      ]);
      final generator = LlmDrillGenerator(
        client: client,
        wordCount: 4,
        sentenceCount: 2,
        courseLessonCount: 2,
        maxAttempts: 2,
        random: Random(7),
      );
      final updates = <DrillStepUpdate>[];
      final outcome = await generator.generateCourse(
        topic: 'family',
        level: DrillLevel.easy,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
        courseId: 'course123',
        lessonCount: 2,
        onUpdate: updates.add,
      );
      expect(outcome.allOk, isTrue);
      expect(outcome.course.lessonTopics, ['Relatives', 'Holidays']);
      expect(outcome.course.id, 'course123');
      expect(outcome.lessons.length, 2);
      expect(outcome.lessons.map((l) => l.round), [1, 2]);
      expect(outcome.lessons.every((l) => l.courseId == 'course123'), isTrue);
      expect(outcome.lessons[0].words.length, 4);
      expect(outcome.lessons[1].words.length, 4);
      final firstWords = outcome.lessons[0].words.map((w) => w.word).toSet();
      final secondWords = outcome.lessons[1].words.map((w) => w.word).toSet();
      expect(firstWords.intersection(secondWords).length, 2);
      expect(secondWords.difference(firstWords), {'弟', '手伝う'});
      expect(outcome.lessons[0].dialogues, isNotEmpty);
      expect(outcome.lessons[1].stories, isNotEmpty);
      expect(
        updates.any(
          (u) => u.id == 'lesson-2-words' && u.state == DrillGenStepState.ok,
        ),
        isTrue,
      );
    });
  });
}
