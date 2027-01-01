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

class _ScriptedClient extends LlmClient {
  _ScriptedClient(this.responder);
  final String Function(String system, String user) responder;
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
    final system = (messages.first['content'] as String?) ?? '';
    final user = (messages.last['content'] as String?) ?? '';
    return responder(system, user);
  }
}

class _DrillScript {
  const _DrillScript({
    required this.sentences,
    required this.dialogues,
    required this.story,
    required this.words,
    this.translations = const {},
    this.conjugations = const [],
    this.course = '["Relatives", "Holidays"]',
  });

  final List<String> sentences;
  final List<String> dialogues;
  final List<String> story;
  final String words;
  final Map<String, String> translations;
  final List<String> conjugations;
  final String course;
}

String _fakeTokenize(String user) => user
    .split('\n')
    .where((l) => l.trim().isNotEmpty)
    .map((l) => l.trim().runes.map((r) => String.fromCharCode(r)).join(' / '))
    .join('\n');

String _respondWithScript(_DrillScript s, String system, String user) {
  if (system.contains('designing a sequential')) return s.course;
  if (system.contains('word tokens separated by')) return _fakeTokenize(user);
  if (system.contains('You translate ')) {
    final lines = user.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return lines
        .map((l) => s.translations[l.trim()] ?? 'Translation')
        .join('\n');
  }
  if (system.contains('dictionary verb | conjugated form')) {
    return s.conjugations.join('\n');
  }
  if (system.contains('plausible wrong translations for a')) {
    final items = user.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return [
      for (var i = 0; i < items.length; i++) ...[
        '${i + 1}: Wrong meaning ${i + 1}a',
        '${i + 1}: Wrong meaning ${i + 1}b',
      ],
    ].join('\n');
  }
  if (system.contains('plausible wrong') && system.contains('choices for a')) {
    final items = user.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return [
      for (var i = 0; i < items.length; i++) ...[
        '${i + 1}: 間違った文${i + 1}い。',
        '${i + 1}: 間違った文${i + 1}ろ。',
      ],
    ].join('\n');
  }
  if (system.contains('wrong answer choices') &&
      system.contains('other English meanings')) {
    final items = user.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return [
      for (var i = 0; i < items.length; i++) ...[
        '${i + 1}: Wrong sense ${i + 1}a',
        '${i + 1}: Wrong sense ${i + 1}b',
      ],
    ].join('\n');
  }
  if (system.contains('wrong answer choices') &&
      system.contains('real Japanese words')) {
    final items = user.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return [
      for (var i = 0; i < items.length; i++) ...[
        '${i + 1}: 間違った語${i + 1}い',
        '${i + 1}: 間違った語${i + 1}ろ',
      ],
    ].join('\n');
  }
  if (system.contains('vocabulary words for a')) return s.words;
  if (system.contains('practice sentences about')) {
    return s.sentences.join('\n');
  }
  if (system.contains('dialogue between two friends')) {
    return [
      for (var i = 0; i < s.dialogues.length; i++)
        '${i.isEven ? 'A' : 'B'}: ${s.dialogues[i]}',
    ].join('\n');
  }
  if (system.contains('mini-story')) return s.story.join('\n');
  return '';
}

const _baseScript = _DrillScript(
  sentences: ['日本の食べ物が好きです。', 'ラーメンを食べたいです。'],
  dialogues: ['何を食べる？', 'ラーメンが食べたいな。'],
  story: ['昨日ラーメンを食べました。', 'とてもおいしかったです。'],
  words: '食べ物 | たべもの | dish | noun\n'
      'ラーメン | らーめん | ramen | noun\n'
      '食べる | たべる | to eat | verb\n'
      'おいしい | おいしい | delicious | adjective\n'
      '好きですか | すきですか | like? | expression',
  translations: {
    '日本の食べ物が好きです。': 'I like Japanese food.',
    'ラーメンを食べたいです。': 'I want to eat ramen.',
    '何を食べる？': 'What will we eat?',
    'ラーメンが食べたいな。': 'I want to eat ramen.',
    '昨日ラーメンを食べました。': 'I ate ramen yesterday.',
    'とてもおいしかったです。': 'It was very delicious.',
  },
  conjugations: ['食べる | 食べます | polite present | to eat'],
);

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

    test('3-field Japanese line with romaji reading keeps native meaning', () {
      final words = parseCustomDrillWords(
        '読者 | doccha | reader\n'
        'キャラクター | kyarakutā | character\n',
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(words.map((w) => w.word), ['読者', 'キャラクター']);
      expect(words.map((w) => w.meaning), ['reader', 'character']);
      expect(words.every((w) => w.reading.isEmpty), isTrue);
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
    test('natural content first, then translation, tokens and vocabulary', () async {
      final client = _ScriptedClient(
        (system, user) => _respondWithScript(_baseScript, system, user),
      );
      final updates = <DrillStepUpdate>[];
      final outcome = await LlmDrillGenerator(client: client).generate(
        topic: 'food',
        level: DrillLevel.normal,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
        onUpdate: updates.add,
      );
      expect(outcome.allOk, isTrue);
      expect(outcome.sentencesFailed, isFalse);
      expect(outcome.resource.sentences.length, 2);
      expect(outcome.resource.sentences.first.native, 'I like Japanese food.');
      expect(outcome.resource.sentences.first.target, '日本の食べ物が好きです。');
      expect(outcome.resource.dialogues.single.lines.length, 2);
      expect(outcome.resource.dialogues.single.lines.first.speaker, 'A');
      expect(outcome.resource.dialogues.single.lines.last.speaker, 'B');
      expect(outcome.resource.dialogues.single.lines.first.native,
          'What will we eat?');
      expect(outcome.resource.stories.single.lines.length, 2);
      expect(outcome.resource.words.length, 4);
      expect(outcome.resource.words.every((w) => w.pos != 'other'), isTrue);
      expect(
        outcome.resource.words.any((w) => w.word.contains('ですか')),
        isFalse,
      );
      expect(outcome.resource.conjugations.single.form, '食べます');
      expect(outcome.resource.source, DrillResourceSource.generated);
      expect(outcome.steps.map((s) => s.id), [
        'sentences',
        'dialogue',
        'story',
        'words',
        'conjugations',
        'distractors',
      ]);
      expect(updates.map((u) => u.state).length, 12);
      expect(outcome.resource.sentences.every((s) => s.nativeDistractors.isNotEmpty), isTrue);
      expect(outcome.resource.sentences.every((s) => s.targetDistractors.isNotEmpty), isTrue);
      expect(outcome.resource.words.every((w) => w.meaningDistractors.isNotEmpty), isTrue);
      expect(outcome.resource.words.every((w) => w.targetDistractors.isNotEmpty), isTrue);
      final systems = client.calls.map((m) => m.first['content'] as String).toList();
      expect(systems.any((t) => t.contains('practice sentences about')), isTrue);
      expect(systems.any((t) => t.contains('dialogue between two friends')), isTrue);
      expect(systems.any((t) => t.contains('mini-story')), isTrue);
      expect(systems.any((t) => t.contains('You translate')), isTrue);
      expect(systems.any((t) => t.contains('word tokens separated by')), isTrue);
      expect(systems.any((t) => t.contains('vocabulary words for a')), isTrue);
      // The word extraction receives the actual generated content lines.
      final wordCall = client.calls.firstWhere(
        (m) => (m.first['content'] as String).contains('vocabulary words for a'),
      );
      final wordUser = wordCall.last['content'] as String;
      expect(wordUser, contains('日本の食べ物が好きです。'));
      expect(wordUser, contains('何を食べる？'));
      expect(wordUser, contains('昨日ラーメンを食べました。'));
    });

    test('retries failed sentence content and succeeds', () async {
      var sentenceCalls = 0;
      final client = _ScriptedClient((system, user) {
        if (system.contains('practice sentences about')) {
          sentenceCalls++;
          if (sentenceCalls == 1) return 'garbage reply';
        }
        return _respondWithScript(_baseScript, system, user);
      });
      final outcome = await LlmDrillGenerator(client: client).generate(
        topic: 'food',
        level: DrillLevel.normal,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(outcome.allOk, isTrue);
      expect(sentenceCalls, greaterThanOrEqualTo(2));
      expect(outcome.resource.sentences.length, 2);
    });

    test('marks sentences failed when content generation keeps failing', () async {
      final client = _ScriptedClient((system, user) {
        if (system.contains('practice sentences about')) return 'garbage reply';
        return _respondWithScript(_baseScript, system, user);
      });
      final outcome = await LlmDrillGenerator(client: client).generate(
        topic: 'food',
        level: DrillLevel.normal,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(outcome.allOk, isFalse);
      expect(outcome.sentencesFailed, isTrue);
      expect(outcome.failedStep?.id, 'sentences');
      expect(outcome.resource.sentences, isEmpty);
      expect(outcome.resource.words, isNotEmpty);
    });

    test('throws clearly when vocabulary extraction fails after retries',
        () async {
      final client = _ScriptedClient((system, user) {
        if (system.contains('vocabulary words for a')) return 'junk';
        return _respondWithScript(_baseScript, system, user);
      });
      final updates = <DrillStepUpdate>[];
      await expectLater(
        LlmDrillGenerator(client: client).generate(
          topic: 'food',
          level: DrillLevel.normal,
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

    test('generateFromWords uses card context hints and supplied words',
        () async {
      final client = _ScriptedClient(
        (system, user) => _respondWithScript(_baseScript, system, user),
      );
      const words = [
        DrillWord(word: '水', meaning: 'water', pos: 'noun'),
        DrillWord(word: 'パン', meaning: 'bread', pos: 'noun'),
        DrillWord(word: '食べる', meaning: 'to eat', pos: 'verb'),
      ];
      final outcome = await LlmDrillGenerator(client: client)
          .generateFromWords(
            topic: 'Your cards',
            level: DrillLevel.normal,
            pair: const LanguagePair(target: 'ja', native_: 'en'),
            words: words,
            contextSentences: const ['今日は水を飲みました。'],
          );
      final sentenceCall = client.calls.firstWhere(
        (m) => (m.first['content'] as String).contains('practice sentences about'),
      );
      expect(sentenceCall.first['content'], contains('今日は水を飲みました。'));
      expect(sentenceCall.first['content'], contains('水 - water'));
      expect(sentenceCall.first['content'], contains('食べる - to eat'));
      final dialogueCall = client.calls.firstWhere(
        (m) => (m.first['content'] as String).contains('dialogue between two friends'),
      );
      expect(dialogueCall.first['content'], contains('水 - water'));
      expect(outcome.resource.source, DrillResourceSource.cards);
      expect(outcome.resource.words.length, 3);
      expect(outcome.resource.sentences, isNotEmpty);
      expect(outcome.resource.dialogues, isNotEmpty);
      expect(outcome.resource.stories, isNotEmpty);
      expect(outcome.resource.conjugations, isNotEmpty);
      expect(outcome.allOk, isTrue);
    });

    test('generateFromWords keeps words when content generation fails',
        () async {
      final client = _ScriptedClient((system, user) {
        if (system.contains('practice sentences about') ||
            system.contains('dialogue between two friends') ||
            system.contains('mini-story')) {
          return 'bad';
        }
        return _respondWithScript(_baseScript, system, user);
      });
      final outcome = await LlmDrillGenerator(client: client)
          .generateFromWords(
            topic: 'Your cards',
            level: DrillLevel.normal,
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
    });

    test('generateNextRound mixes half old with new words and fresh content',
        () async {
      const script = _DrillScript(
        sentences: ['新しい声優は有名です。', 'この作画はきれいです。'],
        dialogues: ['声優はだれ？', 'とても有名だよ。'],
        story: ['昨日新しい声優の話を読みました。', '作画もきれいでした。'],
        words: '声優 | せいゆう | voice actor | noun\n'
            '作画 | さくが | animation drawing | noun\n'
            '有名 | ゆうめい | famous | adjective',
        translations: {
          '新しい声優は有名です。': 'The new voice actor is famous.',
          'この作画はきれいです。': 'This animation drawing is beautiful.',
          '声優はだれ？': 'Who is the voice actor?',
          'とても有名だよ。': 'Very famous.',
          '昨日新しい声優の話を読みました。':
              'Yesterday I read a story about the new voice actor.',
          '作画もきれいでした。': 'The animation drawing was beautiful too.',
        },
      );
      final client = _ScriptedClient(
        (system, user) => _respondWithScript(script, system, user),
      );
      const previous = [
        DrillWord(word: 'アニメ', meaning: 'anime', pos: 'noun'),
        DrillWord(word: '主人公', meaning: 'protagonist', pos: 'noun'),
        DrillWord(word: '最新話', meaning: 'latest episode', pos: 'noun'),
        DrillWord(word: '好き', meaning: 'like', pos: 'adjective'),
        DrillWord(word: '見る', meaning: 'to watch', pos: 'verb'),
        DrillWord(word: '話', meaning: 'story', pos: 'noun'),
      ];
      const previousSentences = [
        DrillSentence(
          target: 'アニメを見ます。',
          tokens: ['アニメ', 'を', '見ます', '。'],
          native: 'I watch anime.',
        ),
        DrillSentence(
          target: '主人公が好きです。',
          tokens: ['主人公', 'が', '好き', 'です', '。'],
          native: 'I like the protagonist.',
        ),
        DrillSentence(
          target: '最新話を見ます。',
          tokens: ['最新話', 'を', '見ます', '。'],
          native: 'I watch the latest episode.',
        ),
        DrillSentence(
          target: '話が面白いです。',
          tokens: ['話', 'が', '面白い', 'です', '。'],
          native: 'The story is interesting.',
        ),
      ];
      final generator = LlmDrillGenerator(client: client);
      final outcome = await generator.generateNextRound(
        topic: 'anime',
        level: DrillLevel.normal,
        pair: const LanguagePair(target: 'ja', native_: 'en'),
        previousWords: previous,
        previousSentences: previousSentences,
        avoidWords: const ['アニメ', '主人公', '最新話', '好き', '見る', '話'],
        avoidSentences: const ['アニメを見ます。'],
        round: 2,
      );
      final wordCall = client.calls.firstWhere(
        (m) => (m.first['content'] as String).contains('vocabulary words for a'),
      );
      expect(wordCall.first['content'], contains('Do not repeat these words'));
      expect(wordCall.first['content'], contains('アニメ'));
      final sentenceCall = client.calls.firstWhere(
        (m) => (m.first['content'] as String).contains('practice sentences about'),
      );
      expect(sentenceCall.first['content'],
          contains('Do not reuse these earlier sentences'));
      expect(outcome.allOk, isTrue);
      expect(outcome.resource.round, 2);
      expect(outcome.resource.completed, isFalse);
      expect(outcome.resource.dialogues, isNotEmpty);
      expect(outcome.resource.stories, isNotEmpty);
      expect(outcome.resource.words.length, 6);
      final words = outcome.resource.words.map((w) => w.word).toSet();
      expect(words, containsAll(['声優', '作画', '有名']));
      expect(
        words.intersection(previous.map((w) => w.word).toSet()).length,
        3,
      );
      expect(outcome.resource.sentences.length, 4);
      final reused = outcome.resource.sentences
          .where((s) => previousSentences.any((p) => p.target == s.target))
          .toList();
      expect(reused.length, 2);
      // Review words are chosen from words that appear in the reused lines.
      final oldWords = outcome.resource.words
          .where((w) => previous.any((p) => p.word == w.word))
          .toList();
      expect(oldWords.length, 3);
      expect(
        oldWords.any((w) => reused.any((s) => s.target.contains(w.word))),
        isTrue,
      );
    });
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
      var wordCalls = 0;
      const lessonOneWords = '母 | はは | mother | noun\n'
          '兄 | あに | older brother | noun\n'
          '笑う | わらう | to laugh | verb\n'
          '庭 | にわ | garden | noun';
      const lessonTwoWords = '弟 | おとうと | younger brother | noun\n'
          '手伝う | てつだう | to help | verb';
      const script = _DrillScript(
        sentences: ['母は庭で笑います。', '兄も笑います。'],
        dialogues: ['母は元気ですか？', 'はい、庭にいます。'],
        story: ['朝、母が笑います。', '兄と庭にいます。'],
        words: lessonOneWords,
        translations: {
          '母は庭で笑います。': 'Mother laughs in the garden.',
          '兄も笑います。': 'Brother laughs too.',
          '母は元気ですか？': 'Is mother well?',
          'はい、庭にいます。': 'Yes, she is in the garden.',
          '朝、母が笑います。': 'In the morning, mother laughs.',
          '兄と庭にいます。': 'I am in the garden with my brother.',
        },
        conjugations: ['笑う | 笑います | polite present | to laugh'],
      );
      const holidayScript = _DrillScript(
        sentences: ['休みの日に家族と過ごします。', 'みんなで料理を作ります。'],
        dialogues: ['休みは何をしますか？', '家族と出かけます。'],
        story: ['休みに家族と公園へ行きました。', '楽しい一日でした。'],
        words: lessonTwoWords,
        translations: {
          '休みの日に家族と過ごします。': 'I spend holidays with my family.',
          'みんなで料理を作ります。': 'We all cook together.',
          '休みは何をしますか？': 'What do you do on holidays?',
          '家族と出かけます。': 'I go out with my family.',
          '休みに家族と公園へ行きました。': 'On the holiday I went to the park with my family.',
          '楽しい一日でした。': 'It was a fun day.',
        },
        conjugations: ['手伝う | 手伝います | polite present | to help'],
      );
      final client = _ScriptedClient((system, user) {
        if (system.contains('vocabulary words for a')) {
          wordCalls++;
          // Lesson 1 and its word step; lesson 2 returns fresh new words.
          return wordCalls <= 1 ? lessonOneWords : lessonTwoWords;
        }
        return _respondWithScript(
          system.contains('Holidays') ? holidayScript : script,
          system,
          user,
        );
      });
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
        level: DrillLevel.normal,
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
      expect(outcome.lessons[0].dialogues, isNotEmpty);
      expect(outcome.lessons[1].stories, isNotEmpty);
      expect(
        outcome.lessons[1].sentences.any(
          (s) => outcome.lessons[0].sentences.any((p) => p.target == s.target),
        ),
        isTrue,
      );
      expect(
        updates.any(
          (u) => u.id == 'lesson-2-words' && u.state == DrillGenStepState.ok,
        ),
        isTrue,
      );
    });
  });
}
