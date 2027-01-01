import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';

DrillResource _premade() => DrillResource.tryParse(
  jsonDecode(
    File('assets/custom_drill/premade/daily_life.json').readAsStringSync(),
  ),
)!;

void main() {
  test('premade sheet parses and its tokens match its sentences', () {
    final resource = _premade();
    expect(resource.topic, 'Everyday life');
    expect(resource.source, DrillResourceSource.premade);
    expect(resource.targetLang, 'ja');
    expect(resource.nativeLang, 'en');
    expect(resource.words.length, 12);
    expect(resource.sentences.length, 8);
    for (final sentence in resource.sentences) {
      expect(
        joinDrillTokens(sentence.tokens, 'ja'),
        sentence.target,
        reason: 'tokens should join to the target sentence',
      );
      expect(sentence.native, isNotEmpty);
    }
    expect(resource.topicWordsFor(resource.sentences.first), isNotEmpty);
  });

  test('resource JSON round-trips and keeps optional fields', () {
    const resource = DrillResource(
      topic: 'sport',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(word: '水', meaning: 'water', pos: 'noun', reading: 'みず'),
        DrillWord(word: '走る', meaning: 'to run', pos: 'verb'),
      ],
      sentences: [
        DrillSentence(
          target: '水を飲みます。',
          native: 'I drink water.',
          tokens: ['水', 'を', '飲みます', '。'],
        ),
      ],
    );
    final parsed = DrillResource.tryParse(
      jsonDecode(jsonEncode(resource.toJson())),
    );
    expect(parsed, isNotNull);
    expect(parsed!.topic, 'sport');
    expect(parsed.level, DrillLevel.normal);
    expect(parsed.source, DrillResourceSource.generated);
    expect(parsed.words.length, 2);
    expect(parsed.words.first.reading, 'みず');
    expect(parsed.sentences.single.native, 'I drink water.');
  });

  test('distractor fields round-trip', () {
    const resource = DrillResource(
      topic: 'manga',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(
          word: '水',
          meaning: 'water',
          pos: 'noun',
          meaningDistractors: ['fire', 'bread'],
          targetDistractors: ['火', 'パン'],
        ),
      ],
      sentences: [
        DrillSentence(
          target: '水を飲みます。',
          native: 'I drink water.',
          tokens: ['水', 'を', '飲みます', '。'],
          nativeDistractors: ['I eat bread.', 'I drink tea.'],
          targetDistractors: ['水を食べます。', 'お茶を飲みます。'],
        ),
      ],
    );
    final parsed = DrillResource.tryParse(
      jsonDecode(jsonEncode(resource.toJson())),
    )!;
    expect(parsed.words.single.meaningDistractors, ['fire', 'bread']);
    expect(parsed.words.single.targetDistractors, ['火', 'パン']);
    expect(parsed.sentences.single.nativeDistractors,
        ['I eat bread.', 'I drink tea.']);
    expect(parsed.sentences.single.targetDistractors,
        ['水を食べます。', 'お茶を飲みます。']);
  });

  test('dialogues, stories and conjugations round-trip', () {
    const resource = DrillResource(
      topic: 'daily life',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [DrillWord(word: '起きる', meaning: 'to get up', pos: 'verb')],
      sentences: [],
      dialogues: [
        DrillDialogue(
          lines: [
            DrillSentence(
              target: 'おはよう。',
              native: 'Good morning.',
              tokens: ['おはよう', '。'],
              speaker: 'A',
            ),
            DrillSentence(
              target: 'おはよう。',
              native: 'Good morning.',
              tokens: ['おはよう', '。'],
              speaker: 'B',
            ),
          ],
        ),
      ],
      stories: [
        DrillStory(
          lines: [
            DrillSentence(
              target: '朝起きます。',
              native: 'I get up in the morning.',
              tokens: ['朝', '起きます', '。'],
            ),
            DrillSentence(
              target: '水を飲みます。',
              native: 'I drink water.',
              tokens: ['水', 'を', '飲みます', '。'],
            ),
          ],
        ),
      ],
      conjugations: [
        DrillConjugation(word: '起きる', form: '起きます', label: 'polite present'),
      ],
    );
    final parsed = DrillResource.tryParse(
      jsonDecode(jsonEncode(resource.toJson())),
    );
    expect(parsed, isNotNull);
    expect(parsed!.dialogues.single.lines.last.speaker, 'B');
    expect(parsed.stories.single.lines.length, 2);
    expect(parsed.conjugations.single.form, '起きます');
    expect(parsed.conjugations.single.label, 'polite present');
  });

  test('cards source round-trips', () {
    const resource = DrillResource(
      topic: 'Your cards',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.cards,
      words: [DrillWord(word: '水', meaning: 'water', pos: 'noun')],
      sentences: [],
    );
    final parsed = DrillResource.tryParse(
      jsonDecode(jsonEncode(resource.toJson())),
    );
    expect(parsed!.source, DrillResourceSource.cards);
  });

  test('malformed resources are rejected cleanly', () {
    expect(DrillResource.tryParse(null), isNull);
    expect(DrillResource.tryParse(<String, dynamic>{}), isNull);
    expect(
      DrillResource.tryParse({
        'topic': 'x',
        'targetLang': 'ja',
        'nativeLang': 'en',
        'words': [],
      }),
      isNull,
    );
  });

  test('joinDrillTokens handles Japanese and spaced languages', () {
    expect(joinDrillTokens(['私', 'は', '水', '。'], 'ja'), '私は水。');
    expect(
      joinDrillTokens(['I', 'drink', 'water', '.'], 'en'),
      'I drink water.',
    );
    expect(
      joinDrillTokens(['Hello', ',', 'world', '!'], 'es'),
      'Hello, world!',
    );
  });

  test('normalizeDrillPos maps loose labels', () {
    expect(normalizeDrillPos('noun phrase'), 'noun');
    expect(normalizeDrillPos('adverb'), 'adverb');
    expect(normalizeDrillPos('adjective (keiyoushi)'), 'adjective');
    expect(normalizeDrillPos('ichidan verb'), 'verb');
    expect(normalizeDrillPos('expression'), 'expression');
    expect(normalizeDrillPos(''), 'other');
  });

  test('punctuation is ignored as a word and split from word edges', () {
    expect(isDrillPunctuation('。'), isTrue);
    expect(isDrillPunctuation('！'), isTrue);
    expect(isDrillPunctuation('水'), isFalse);
    expect(displayDrillTokens(['私', 'は', 'です。']), ['私', 'は', 'です', '。']);
    expect(displayDrillTokens(['水', '。']), ['水', '。']);
    expect(displayDrillTokens(['water', '.']), ['water', '.']);
  });

  test('buildDrillSession builds all core kinds from the premade sheet', () {
    final session = buildDrillSession(_premade(), random: Random(7));
    final kinds = session.exercises.map((e) => e.kind).toList();
    expect(session.introWords.length, 5);
    expect(kinds.where((k) => k == DrillKind.matchPairs).length, 2);
    expect(kinds.where((k) => k == DrillKind.wordOrder).length, 3);
    expect(kinds.where((k) => k == DrillKind.wordBank).length, 1);
    expect(kinds.where((k) => k == DrillKind.multipleChoice).length, 3);
    expect(kinds.where((k) => k == DrillKind.cloze).length, 1);
    expect(kinds.where((k) => k == DrillKind.errorCorrection).length, 1);
    expect(kinds.where((k) => k == DrillKind.typedTranslation).length, 1);
    expect(kinds.where((k) => k == DrillKind.typedSentence).length, 1);
    expect(kinds.where((k) => k == DrillKind.dialogue).length, 1);
    expect(kinds.where((k) => k == DrillKind.story).length, 2);
    expect(kinds.where((k) => k == DrillKind.particle).length, 1);
    expect(kinds.where((k) => k == DrillKind.conjugation).length, 1);
    expect(kinds.where((k) => k == DrillKind.listening).length, 2);
    expect(kinds.where((k) => k == DrillKind.meaningChoice).length, 1);
    expect(kinds.where((k) => k == DrillKind.typedCloze).length, 1);
    expect(kinds.where((k) => k == DrillKind.sentenceMatch).length, 1);
    expect(kinds.where((k) => k == DrillKind.grammarChoice).length, 1);
    expect(kinds.where((k) => k == DrillKind.listenTap).length, 1);
    expect(session.exercises.length, 25);
    // Smooth path: word recognition, sentence-with-blank bridge, then
    // sentence building and production.
    int difficulty(DrillExercise e) => switch (e) {
      MatchPairsExercise() => 0,
      MultipleChoiceExercise e => e.isSentence ? 3 : 1,
      ListeningExercise e => e.isSentence ? 3 : 1,
      ClozeExercise() => 2,
      MeaningChoiceExercise() => 1,
      TypedClozeExercise() => 3,
      SentenceMatchExercise() => 1,
      ConjugationExercise() => 3,
      GrammarChoiceExercise() => 3,
      StoryComprehensionExercise() => 3,
      WordOrderExercise e => e.hasDistractors ? 4 : 3,
      ParticleExercise() => 3,
      DialogueExercise() => 3,
      StoryFillExercise() => 3,
      ListenTapExercise() => 4,
      TypedTranslationExercise() => 5,
      TypedSentenceExercise() => 5,
      ErrorCorrectionExercise() => 6,
    };
    final difficulties = session.exercises.map(difficulty).toList();
    expect(
      difficulties,
      orderedEquals([...difficulties]..sort()),
      reason: 'drills should move from easy to hard',
    );

    for (final exercise in session.exercises) {
      switch (exercise) {
        case MatchPairsExercise e:
          expect(e.pairs.length, inInclusiveRange(2, 4));
        case WordOrderExercise e:
          expect(e.tokens, isNotEmpty);
          expect(e.tokens.any(isDrillPunctuation), isFalse);
          expect(e.bank.any(isDrillPunctuation), isFalse);
          if (e.hasDistractors) {
            expect(e.bank.length, greaterThan(e.tokens.length));
            expect(e.bank, containsAll(e.tokens));
            expect(e.extraDistractors, isNotEmpty);
          } else {
            expect([...e.bank]..sort(), [...e.tokens]..sort());
            expect(e.bank, isNot(equals(e.tokens)));
          }
          expect(
            e.target.replaceAll(RegExp(r'[。、！？]'), ''),
            joinDrillTokens(e.tokens, 'ja'),
          );
          expect(e.native, isNotEmpty);
        case MultipleChoiceExercise e:
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.correctIndex, inInclusiveRange(0, e.options.length - 1));
          expect(e.prompt, isNotEmpty);
        case ClozeExercise e:
          expect(e.tokens[e.blankIndex], e.answer);
          expect(isDrillPunctuation(e.answer), isFalse);
          expect(e.options[e.correctIndex], e.answer);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.target, joinDrillTokens(e.tokens, 'ja'));
          expect(e.native, isNotEmpty);
        case ErrorCorrectionExercise e:
          expect(e.tokens[e.wrongIndex], e.wrongToken);
          expect(e.wrongToken, isNot(e.correction));
          expect(e.options[e.correctIndex], e.correction);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.target, isNotEmpty);
          expect(e.native, isNotEmpty);
        case TypedTranslationExercise e:
          expect(e.isCorrect(e.meaning), isTrue);
          expect(e.isCorrect('definitely wrong'), isFalse);
        case TypedSentenceExercise e:
          expect(e.isCorrect(e.target), isTrue);
          expect(e.isCorrect('definitely wrong'), isFalse);
          expect(e.prompt, isNotEmpty);
        case DialogueExercise e:
          expect(e.lines.length, greaterThanOrEqualTo(2));
          expect(e.blankIndex, inInclusiveRange(0, e.lines.length - 1));
          expect(e.options[e.correctIndex], e.answer);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.answer, isNotEmpty);
        case StoryFillExercise e:
          expect(e.lineTokens[e.blankTokenIndex], e.answer);
          expect(isDrillPunctuation(e.answer), isFalse);
          expect(e.options[e.correctIndex], e.answer);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.native, isNotEmpty);
        case StoryComprehensionExercise e:
          expect(e.options[e.correctIndex], e.answer);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.question, isNotEmpty);
        case ParticleExercise e:
          expect(e.tokens[e.blankIndex], e.answer);
          expect(isDrillPunctuation(e.answer), isFalse);
          expect(e.options[e.correctIndex], e.answer);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
          expect(e.target, joinDrillTokens(e.tokens, 'ja'));
        case ConjugationExercise e:
          expect(e.form, isNotEmpty);
          expect(e.form, isNot(e.word.word));
          expect(e.label, isNotEmpty);
          expect(e.options[e.correctIndex], e.form);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
        case ListeningExercise e:
          expect(e.prompt, isNotEmpty);
          expect(e.options[e.correctIndex], isNotEmpty);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
        case MeaningChoiceExercise e:
          expect(e.word.word, isNotEmpty);
          expect(e.options[e.correctIndex], e.word.word);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
        case TypedClozeExercise e:
          expect(e.tokens[e.blankIndex], e.answer);
          expect(e.isCorrect(e.answer), isTrue);
          expect(e.isCorrect('definitely wrong'), isFalse);
        case SentenceMatchExercise e:
          expect(e.pairs.length, inInclusiveRange(2, 3));
        case GrammarChoiceExercise e:
          expect(e.prompt, isNotEmpty);
          expect(e.options[e.correctIndex], isNotEmpty);
          expect(e.options.length, inInclusiveRange(2, 4));
          expect(e.options.toSet().length, e.options.length);
        case ListenTapExercise e:
          expect(e.tokens.length, greaterThanOrEqualTo(2));
          expect(e.bank, containsAll(e.tokens));
          expect(e.bank.length, greaterThan(e.tokens.length));
          expect(e.bank.any(isDrillPunctuation), isFalse);
          expect(e.target, isNotEmpty);
          expect(e.native, isNotEmpty);
      }
    }
  });

  test('word-level focus words are distinct, so one word cannot dominate', () {
    final resource = DrillResource(
      topic: 'anime',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: const [
        DrillWord(word: 'アニメ', meaning: 'anime', pos: 'noun'),
        DrillWord(word: '映画', meaning: 'movie', pos: 'noun'),
        DrillWord(word: '見る', meaning: 'to watch', pos: 'verb'),
        DrillWord(word: '好き', meaning: 'like', pos: 'adjective'),
        DrillWord(word: '面白い', meaning: 'interesting', pos: 'adjective'),
        DrillWord(word: '話', meaning: 'story', pos: 'noun'),
      ],
      sentences: const [
        DrillSentence(
          target: 'アニメを見る。',
          tokens: ['アニメ', 'を', '見る', '。'],
          native: 'I watch anime.',
        ),
        DrillSentence(
          target: 'アニメが好きです。',
          tokens: ['アニメ', 'が', '好き', 'です', '。'],
          native: 'I like anime.',
        ),
        DrillSentence(
          target: 'アニメは面白いです。',
          tokens: ['アニメ', 'は', '面白い', 'です', '。'],
          native: 'Anime is interesting.',
        ),
        DrillSentence(
          target: 'アニメの話を見る。',
          tokens: ['アニメ', 'の', '話', 'を', '見る', '。'],
          native: 'I watch an anime story.',
        ),
      ],
    );
    for (var seed = 0; seed < 20; seed++) {
      final session = buildDrillSession(resource, random: Random(seed));
      final focus = <String>[];
      for (final e in session.exercises) {
        if (e is MultipleChoiceExercise && !e.isSentence) {
          expect(e.focusWord, isNotNull);
          focus.add(e.focusWord!);
        } else if (e is TypedTranslationExercise) {
          focus.add(e.focusWord);
        } else if (e is ClozeExercise) {
          expect(e.focusWord, isNotNull);
          focus.add(e.focusWord!);
        } else if (e is ErrorCorrectionExercise) {
          expect(e.focusWord, isNotNull);
          focus.add(e.focusWord!);
        }
      }
      expect(
        focus.toSet().length,
        focus.length,
        reason: 'no word should be the focus answer twice in one lesson',
      );
      expect(focus, isNotEmpty);
      // Word order banks never turn the full stop into a tile.
      for (final e in session.exercises.whereType<WordOrderExercise>()) {
        expect(e.bank, isNot(contains('。')));
        expect(e.tokens, isNot(contains('。')));
        expect(e.target, endsWith('。'));
      }
    }
  });

  test(
    'enabled drill kinds filter the lesson without touching the default',
    () {
      final resource = _premade();
      final all = buildDrillSession(resource, random: Random(1));
      expect(
        all.exercises.map((e) => e.kind).toSet(),
        containsAll(kAllDrillKinds),
      );

      final only = buildDrillSession(
        resource,
        random: Random(1),
        enabledKinds: {DrillKind.multipleChoice, DrillKind.cloze},
      );
      expect(only.exercises, isNotEmpty);
      expect(
        only.exercises.every(
          (e) =>
              e.kind == DrillKind.multipleChoice || e.kind == DrillKind.cloze,
        ),
        isTrue,
      );

      final none = buildDrillSession(
        resource,
        random: Random(1),
        enabledKinds: {},
      );
      expect(none.exercises, isEmpty);
    },
  );

  test('word-only resource still yields word drills', () {
    const resource = DrillResource(
      topic: 'numbers',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(word: '一', meaning: 'one', pos: 'noun'),
        DrillWord(word: '二', meaning: 'two', pos: 'noun'),
        DrillWord(word: '三', meaning: 'three', pos: 'noun'),
        DrillWord(word: '四', meaning: 'four', pos: 'noun'),
      ],
      sentences: [],
    );
    final session = buildDrillSession(resource, random: Random(3));
    expect(session.exercises, isNotEmpty);
    expect(
      session.exercises.every(
        (e) =>
            e.kind == DrillKind.matchPairs ||
            e.kind == DrillKind.multipleChoice ||
            e.kind == DrillKind.meaningChoice ||
            e.kind == DrillKind.typedTranslation ||
            e.kind == DrillKind.listening,
      ),
      isTrue,
    );
    expect(
      session.exercises.where((e) => e.kind == DrillKind.wordOrder),
      isEmpty,
    );
  });

  test('generated distractors become smart choices and tasks are never repeated',
      () {
    const resource = DrillResource(
      topic: 'manga',
      level: DrillLevel.normal,
      targetLang: 'ja',
      nativeLang: 'en',
      source: DrillResourceSource.generated,
      words: [
        DrillWord(
          word: '水',
          meaning: 'water',
          pos: 'noun',
          meaningDistractors: ['firewood', 'bread'],
          targetDistractors: ['火', 'パン'],
        ),
        DrillWord(
          word: '火',
          meaning: 'fire',
          pos: 'noun',
          meaningDistractors: ['water', 'bread'],
          targetDistractors: ['水', 'パン'],
        ),
        DrillWord(
          word: 'パン',
          meaning: 'bread',
          pos: 'noun',
          meaningDistractors: ['water', 'fire'],
          targetDistractors: ['水', '火'],
        ),
        DrillWord(
          word: '飲む',
          meaning: 'to drink',
          pos: 'verb',
          meaningDistractors: ['to eat', 'to sleep'],
          targetDistractors: ['食べる', '寝る'],
        ),
      ],
      sentences: [
        DrillSentence(
          target: '水を飲みます。',
          native: 'I drink water.',
          tokens: ['水', 'を', '飲みます', '。'],
          nativeDistractors: ['I eat bread.', 'I drink tea.'],
          targetDistractors: ['水を食べます。', 'お茶を飲みます。'],
        ),
        DrillSentence(
          target: '火を見ます。',
          native: 'I look at the fire.',
          tokens: ['火', 'を', '見ます', '。'],
          nativeDistractors: ['I make a fire.', 'I look at the water.'],
          targetDistractors: ['火を消します。', '水を見ます。'],
        ),
        DrillSentence(
          target: 'パンを食べます。',
          native: 'I eat bread.',
          tokens: ['パン', 'を', '食べます', '。'],
          nativeDistractors: ['I buy bread.', 'I eat rice.'],
          targetDistractors: ['パンを買います。', 'ご飯を食べます。'],
        ),
      ],
      dialogues: [
        DrillDialogue(
          lines: [
            DrillSentence(
              target: '何を飲みますか？',
              native: 'What do you drink?',
              tokens: ['何', 'を', '飲みます', 'か', '？'],
              speaker: 'A',
            ),
            DrillSentence(
              target: '水を飲みます。',
              native: 'I drink water.',
              tokens: ['水', 'を', '飲みます', '。'],
              speaker: 'B',
              targetDistractors: ['水を食べます。', 'お茶を飲みます。'],
            ),
          ],
        ),
      ],
      stories: [
        DrillStory(
          lines: [
            DrillSentence(
              target: '朝、水を飲みます。',
              native: 'In the morning, I drink water.',
              tokens: ['朝', '、', '水', 'を', '飲みます', '。'],
              targetDistractors: ['朝、水を食べます。'],
            ),
            DrillSentence(
              target: 'パンを食べます。',
              native: 'I eat bread.',
              tokens: ['パン', 'を', '食べます', '。'],
              targetDistractors: ['パンを飲みます。'],
            ),
          ],
        ),
      ],
      conjugations: [
        DrillConjugation(
          word: '飲む',
          form: '飲みます',
          label: 'polite present',
          meaning: 'to drink',
        ),
      ],
    );
    for (var seed = 0; seed < 15; seed++) {
      final session = buildDrillSession(resource, random: Random(seed));
      final signatures = <String>{};
      for (final e in session.exercises) {
        final key = switch (e) {
          MatchPairsExercise x =>
            'm:${x.pairs.map((w) => w.word).join(',')}',
          SentenceMatchExercise x => 'sm:${x.pairs.length}',
          WordOrderExercise x => 'wo:${x.target}',
          MultipleChoiceExercise x => 'mc:${x.prompt}:${x.options[x.correctIndex]}',
          MeaningChoiceExercise x => 'mcw:${x.word.word}',
          ClozeExercise x => 'cl:${x.target}:${x.answer}',
          TypedClozeExercise x => 'tcl:${x.target}:${x.answer}',
          ErrorCorrectionExercise x => 'ec:${x.target}:${x.wrongToken}',
          TypedTranslationExercise x => 'tt:${x.word.word}',
          TypedSentenceExercise x => 'ts:${x.target}',
          DialogueExercise x => 'dl:${x.answer}',
          StoryFillExercise x => 'sf:${x.answer}',
          StoryComprehensionExercise x => 'sc:${x.answer}',
          ParticleExercise x => 'pa:${x.target}:${x.answer}',
          ConjugationExercise x => 'cj:${x.word.word}:${x.form}',
          ListeningExercise x => 'li:${x.prompt}',
          GrammarChoiceExercise x => 'gr:${x.prompt}:${x.options[x.correctIndex]}',
          ListenTapExercise x => 'lt:${x.target}',
        };
        expect(signatures.add(key), isTrue,
            reason: 'duplicate task at seed=$seed: $key');
      }
      // Smart generated distractors are preferred over unrelated lesson text.
      for (final e in session.exercises) {
        if (e is MultipleChoiceExercise && !e.isSentence) {
          final word = resource.words.firstWhere((w) => w.word == e.prompt);
          expect(
            e.options.any(word.meaningDistractors.contains),
            isTrue,
            reason: word.word,
          );
        }
        if (e is MeaningChoiceExercise) {
          expect(
            e.options.any(e.word.targetDistractors.contains),
            isTrue,
            reason: e.word.word,
          );
        }
        if (e is MultipleChoiceExercise && e.isSentence) {
          final sentence =
              resource.sentences.firstWhere((s) => s.target == e.prompt);
          expect(
            e.options.any(sentence.nativeDistractors.contains),
            isTrue,
            reason: e.prompt,
          );
        }
        if (e is GrammarChoiceExercise) {
          final correct = e.options[e.correctIndex];
          final sentence =
              resource.sentences.firstWhere((s) => s.target == correct);
          expect(
            e.options.any(sentence.targetDistractors.contains),
            isTrue,
            reason: correct,
          );
        }
      }
    }
  });

  test('levels are renamed and old stored levels migrate', () {
    expect(DrillLevel.values.map((l) => l.label).toList(), [
      'Beginner',
      'Normal',
      'Intermediate',
      'Advanced',
    ]);
    expect(DrillLevel.beginner.wordCount, 5);
    expect(DrillLevel.normal.wordCount, 6);
    expect(DrillLevel.intermediate.wordCount, 7);
    expect(DrillLevel.advanced.wordCount, 8);
    expect(DrillLevel.beginner.sentenceCount, 3);
    expect(DrillLevel.normal.sentenceCount, 4);
    expect(DrillLevel.intermediate.sentenceCount, 5);
    expect(DrillLevel.advanced.sentenceCount, 6);

    Map<String, dynamic> legacy(String level) => {
      'version': 1,
      'topic': 'manga',
      'level': level,
      'targetLang': 'ja',
      'nativeLang': 'en',
      'source': 'generated',
      'words': [
        {'word': '水', 'meaning': 'water', 'pos': 'noun'},
      ],
      'sentences': [],
    };
    expect(DrillResource.tryParse(legacy('easy'))!.level, DrillLevel.normal);
    expect(
      DrillResource.tryParse(legacy('normal'))!.level,
      DrillLevel.intermediate,
    );
    expect(
      DrillResource.tryParse(legacy('advanced'))!.level,
      DrillLevel.advanced,
    );
    // New version-2 files keep the new ids unchanged.
    expect(DrillResource.tryParse(legacy('normal')!..['version'] = 2)!.level,
        DrillLevel.normal);
    expect(
      DrillResource.tryParse(
        legacy('beginner')!..['version'] = 2,
      )!.level,
      DrillLevel.beginner,
    );
  });

  test('typed sentence ignores punctuation and spacing', () {
    const jp = TypedSentenceExercise(
      prompt: 'I drink water.',
      target: '私は水を飲みます。',
      targetLang: 'ja',
    );
    expect(jp.isCorrect('私は水を飲みます'), isTrue);
    expect(jp.isCorrect(' 私は 水を 飲みます '), isTrue);
    expect(jp.isCorrect('私は水を食べます'), isFalse);

    const es = TypedSentenceExercise(
      prompt: 'I drink water.',
      target: 'Yo bebo agua.',
      targetLang: 'es',
    );
    expect(es.isCorrect('yo bebo agua'), isTrue);
    expect(es.isCorrect('Yo bebo agua!'), isTrue);
    expect(es.isCorrect('Yo bebo leche'), isFalse);
  });

  test('typed translation accepts flexible meanings', () {
    final ex = TypedTranslationExercise(
      word: const DrillWord(word: '走る', meaning: 'to run / dash', pos: 'verb'),
      meaning: 'to run / dash',
      pos: 'verb',
    );
    expect(ex.isCorrect('run'), isTrue);
    expect(ex.isCorrect('To RUN!'), isTrue);
    expect(ex.isCorrect('dash'), isTrue);
    expect(ex.isCorrect('walk'), isFalse);
    expect(ex.isCorrect(''), isFalse);
  });

  test('feedback sound assets exist for every target format', () {
    for (final path in const [
      'assets/sounds/custom_drill_correct.wav',
      'assets/sounds/custom_drill_correct.ogg',
      'assets/sounds/custom_drill_wrong.wav',
      'assets/sounds/custom_drill_wrong.ogg',
    ]) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: path);
      expect(file.lengthSync(), greaterThan(1000), reason: path);
    }
  });
}
