// Grammar mode: universal prompts and scoped injections, small-call
// generation pipeline, minimal-pair exercise building, and resource storage.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/prompts/prompt_system.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_engine.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_generator.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_prompts.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_store.dart';

class _Responder extends LlmClient {
  _Responder(this.reply);
  final List<String> Function(String system, String user) reply;
  final List<String> systems = [];
  final List<String> users = [];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    final system = (messages.first['content'] as String?) ?? '';
    final user = (messages.last['content'] as String?) ?? '';
    systems.add(system);
    users.add(user);
    return reply(system, user).join('\n');
  }
}

DrillResource _grammarResource() => DrillResource(
  mode: DrillMode.grammar,
  topic: 'Modal verbs',
  level: DrillLevel.normal,
  targetLang: 'en',
  nativeLang: 'ru',
  source: DrillResourceSource.generated,
  words: const [],
  sentences: [
    DrillSentence(
      target: 'The house is big.',
      native: 'Дом большой.',
      tokens: ['The', 'house', 'is', 'big.'],
      targetDistractors: ['The house are big.', 'The house be big.'],
    ),
    DrillSentence(
      target: 'She can swim.',
      native: 'Она умеет плавать.',
      tokens: ['She', 'can', 'swim.'],
      targetDistractors: ['She must swim.', 'She should swim.'],
    ),
    DrillSentence(
      target: 'They are ready.',
      native: 'Они готовы.',
      tokens: ['They', 'are', 'ready.'],
      targetDistractors: ['They is ready.'],
    ),
    DrillSentence(
      target: 'I must go home.',
      native: 'Я должен идти домой.',
      tokens: ['I', 'must', 'go', 'home.'],
    ),
  ],
  grammarIntro: const DrillGrammarIntro(
    overview: 'Use is with he, she and it. Modals go before the base verb.',
    rules: ['he / she / it - is', 'modal + base verb'],
    examples: [
      DrillSentence(
        target: 'The house is big.',
        native: 'Дом большой.',
        tokens: ['The', 'house', 'is', 'big.'],
      ),
    ],
  ),
);

void main() {
  group('Grammar prompts and injections', () {
    final pair = LanguagePair(target: 'ja', native_: 'en');

    test('every grammar prompt has its own editable base and default injections', () {
      const ids = [
        PromptId.customDrillGrammarIntro,
        PromptId.customDrillGrammarRules,
        PromptId.customDrillGrammarExamples,
        PromptId.customDrillGrammarSentences,
        PromptId.customDrillGrammarWrong,
      ];
      final pm = PromptManager('');
      final texts = <String>{};
      for (final id in ids) {
        final def = PromptRegistry.prompts[id]!;
        expect(def.category, PromptCategory.customDrill);
        expect(def.defaultText, isNotEmpty);
        expect(def.defaultInjections, contains('grammar_coach'));
        expect(def.defaultInjections, contains('ja_cd_grammar_rules'));
        texts.add(def.defaultText);
      }
      expect(texts.length, ids.length);
      expect(pm.compose(PromptId.customDrillGrammarIntro, pair: pair),
          contains('Japanese grammar'));
      expect(pm.compose(PromptId.customDrillGrammarIntro, pair: pair),
          contains('learner-friendly'));
    });

    test('scope injections apply only to the matching target language', () {
      final pm = PromptManager('');
      expect(
        pm.compose(PromptId.customDrillGrammarWrong, pair: pair),
        contains('kana and kanji only'),
      );
      expect(
        pm.compose(
          PromptId.customDrillGrammarWrong,
          pair: const LanguagePair(target: 'ru', native_: 'en'),
        ),
        isNot(contains('kana and kanji only')),
      );
    });

    test('grammar slot filler is safe against braces in the user topic', () {
      final filled = fillCustomDrillGrammarPrompt(
        PromptRegistry.customDrillGrammarIntroBase,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        topic: 'verb {potential} form',
        count: 3,
      );
      expect(filled, contains('verb {potential} form'));
      expect(filled, isNot(contains('{target}')));
      expect(filled, isNot(contains('{count}')));
    });
  });

  group('Grammar resource', () {
    test('round-trips without a word bank and with a structured intro', () {
      final resource = _grammarResource();
      final decoded = DrillResource.tryParse(jsonDecode(jsonEncode(resource.toJson())));
      expect(decoded, isNotNull);
      expect(decoded!.mode, DrillMode.grammar);
      expect(decoded.words, isEmpty);
      expect(decoded.sentences.length, 4);
      expect(decoded.grammarIntro?.overview, contains('Modals go before'));
      expect(decoded.grammarIntro?.rules, ['he / she / it - is', 'modal + base verb']);
      expect(decoded.grammarIntro?.examples.single.target, 'The house is big.');
      expect(decoded.sentences.first.targetDistractors,
          ['The house are big.', 'The house be big.']);
    });

    test('vocabulary resources still require a word bank', () {
      final json = _grammarResource().toJson()..remove('mode');
      expect(DrillResource.tryParse(json), isNull);
    });

    test('store keeps grammar and vocabulary cache files separate', () {
      final store = CustomDrillStore('/tmp/opencode/cd_store_test');
      final grammar = _grammarResource();
      final vocab = DrillResource(
        topic: grammar.topic,
        level: DrillLevel.normal,
        targetLang: 'en',
        nativeLang: 'ru',
        source: DrillResourceSource.generated,
        words: [
          const DrillWord(word: 'house', meaning: 'дом', pos: 'noun'),
        ],
        sentences: grammar.sentences,
      );
      expect(store.filePathFor(grammar), isNot(store.filePathFor(vocab)));
      expect(store.filePathFor(vocab), isNot(contains('grammar_')));
    });
  });

  group('Grammar session builder', () {
    test('builds only grammar-focused tasks without a word bank', () {
      final session = buildGrammarSession(
        _grammarResource(),
        random: Random(7),
      );
      final kinds = session.exercises.map((e) => e.kind).toSet();

      expect(kinds, contains(DrillKind.grammarChoice));
      expect(kinds, contains(DrillKind.cloze));
      expect(kinds, contains(DrillKind.wordOrder));
      expect(kinds, contains(DrillKind.errorCorrection));
      expect(kinds, contains(DrillKind.typedCloze));
      for (final excluded in [
        DrillKind.matchPairs,
        DrillKind.wordBank,
        DrillKind.story,
        DrillKind.dialogue,
        DrillKind.listening,
        DrillKind.typedTranslation,
      ]) {
        expect(kinds, isNot(contains(excluded)));
      }
      expect(session.introWords, isEmpty);
      expect(session.grammarIntro?.overview, contains('Modals'));
    });

    test('cloze and error correction use minimal-pair grammar forms', () {
      final session = buildGrammarSession(_grammarResource(), random: Random(3));
      final cloze = session.exercises
          .whereType<ClozeExercise>()
          .firstWhere((e) => e.native == 'Дом большой.');
      expect(cloze.answer, 'is');
      expect(cloze.options, contains('are'));
      expect(cloze.options, contains('be'));
      final error = session.exercises
          .whereType<ErrorCorrectionExercise>()
          .firstWhere((e) => e.native == 'Дом большой.');
      expect(error.correction, 'is');
      expect(error.wrongToken, anyOf('are', 'be'));
      expect(error.options, contains('be'));
      expect(
        joinDrillTokens(error.tokens, 'en'),
        anyOf('The house are big.', 'The house be big.'),
      );
      final choice = session.exercises
          .whereType<GrammarChoiceExercise>()
          .firstWhere((e) => e.prompt == 'Дом большой.');
      expect(choice.options, contains('The house is big.'));
      expect(choice.options, contains('The house are big.'));
    });

    test('Japanese sentences produce minimal-pair grammar tasks', () {
      final ja = DrillResource(
        mode: DrillMode.grammar,
        topic: 'Potential form',
        level: DrillLevel.normal,
        targetLang: 'ja',
        nativeLang: 'en',
        source: DrillResourceSource.generated,
        words: const [],
        sentences: [
          DrillSentence(
            target: '私は本を読みます。',
            native: 'I read a book.',
            tokens: ['私', 'は', '本', 'を', '読みます', '。'],
            targetDistractors: ['私は本を読めます。'],
          ),
        ],
      );
      final session = buildGrammarSession(ja, random: Random(1));
      final cloze = session.exercises.whereType<ClozeExercise>().first;
      expect(cloze.answer, '読みます');
      expect(cloze.options, contains('読めます'));
      final error = session.exercises.whereType<ErrorCorrectionExercise>().first;
      expect(error.correction, '読みます');
      expect(error.wrongToken, '読めます');
      expect(error.tokens.join(), '私は本を読めます。');
    });
  });

  group('Grammar generator', () {
    test('uses small separate calls for intro, rules, examples, practice and wrong forms', () async {
      const enRu = LanguagePair(target: 'en', native_: 'ru');
      final client = _Responder((system, user) {
        if (system.contains('Explain how')) {
          return ['Use is for he, she and it. Modals always take the base verb without to.'];
        }
        if (system.contains('List exactly 4 key rules')) {
          return [
            'he / she / it - is',
            'modal + base verb',
            'are - you / we / they',
            'be - infinitive after modals',
          ];
        }
        if (system.contains('short, clear example sentences')) {
          return ['The house is big.', 'She can swim.'];
        }
        if (system.contains('natural English sentences that use')) {
          return ['The house is big.', 'She can swim.', 'They are ready.'];
        }
        if (system.contains('minimal-pair grammar mistakes')) {
          return [
            '1: The house are big.',
            '1: The house be big.',
            '2: She must swim.',
            '3: They is ready.',
          ];
        }
        if (system.contains('You translate')) {
          return [
            for (final line in user.split('\n'))
              switch (line) {
                'The house is big.' => 'Дом большой.',
                'She can swim.' => 'Она умеет плавать.',
                'They are ready.' => 'Они готовы.',
                _ => 'Перевод',
              },
          ];
        }
        if (system.contains('word tokens separated by')) {
          return [
            for (final line in user.split('\n')) line.split(' ').join(' / '),
          ];
        }
        return [''];
      });
      final generator = LlmDrillGenerator(client: client);
      final updates = <String>[];
      final outcome = await generator.generateGrammar(
        topic: 'to be and modal verbs',
        pair: enRu,
        round: 1,
        onUpdate: (u) => updates.add('${u.id}:${u.state.name}'),
      );
      expect(outcome.allOk, isTrue);
      expect(outcome.resource.mode, DrillMode.grammar);
      expect(outcome.resource.words, isEmpty);
      expect(outcome.resource.grammarIntro?.overview, contains('Modals'));
      expect(outcome.resource.grammarIntro?.rules.length, 4);
      expect(
        outcome.resource.grammarIntro?.examples.map((e) => e.target),
        contains('The house is big.'),
      );
      expect(outcome.resource.sentences.length, 3);
      expect(outcome.resource.sentences.first.targetDistractors,
          ['The house are big.', 'The house be big.']);
      expect(updates, contains('grammar-intro:running'));
      expect(updates, contains('grammar-wrong:ok'));
      // Separate calls rather than one big generation call.
      expect(client.systems.length, greaterThanOrEqualTo(7));
      expect(
        client.systems.where((s) => s.contains('Explain how')).length,
        1,
      );
    });
  });
}
