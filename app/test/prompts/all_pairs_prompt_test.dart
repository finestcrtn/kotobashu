import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/prompts/prompt_system.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_prompts.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_prompts.dart';

void main() {
  late Directory tmp;
  late PromptManager m;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('all_pairs_prompt_test_');
    m = PromptManager(tmp.path);
    await m.load();
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('every prompt composes for every pair of the 31 languages', () {
    final langs = LanguagePair.supportedLanguages;
    expect(langs.length, 31);
    var count = 0;
    for (final native in langs) {
      for (final target in langs) {
        if (native == target) continue;
        final pair = LanguagePair(target: target, native_: native);
        for (final id in PromptId.values) {
          final text = m.compose(
            id,
            pair: pair,
            levelText: id == PromptId.master ? 'LEVEL TEXT' : '',
            personalityText: id == PromptId.master ? 'PERSONA TEXT' : '',
          );
          expect(text.trim(), isNotEmpty, reason: '${id.name} $native-$target');
          // Pair/dynamic slots must be substituted by the composer. Call-time
          // slots ({msg}, {topic}, ...) are filled by the caller later.
          for (final slot in const [
            '{target}',
            '{native}',
            '{level_text}',
            '{personality_text}',
            '{script_rules}',
            '{example}',
          ]) {
            expect(
              text.contains(slot),
              isFalse,
              reason: '${id.name} $native-$target left $slot',
            );
          }
          count++;
        }
      }
    }
    expect(count, 31 * 30 * PromptId.values.length);
  });

  test('Japanese target rules appear only when Japanese is the target', () {
    const enJa = LanguagePair(target: 'ja', native_: 'en');
    const jaEn = LanguagePair(target: 'en', native_: 'ja');
    const ruJa = LanguagePair(target: 'ja', native_: 'ru');

    for (final pair in const [enJa, ruJa]) {
      expect(m.compose(PromptId.master, pair: pair), contains('kana and kanji only'));
      expect(m.compose(PromptId.explain, pair: pair), contains('For Japanese:'));
      expect(m.compose(PromptId.correct, pair: pair), contains('Romaji inside Japanese text is a mistake'));
      expect(m.compose(PromptId.wordLookup, pair: pair), contains('JAPANESE READINGS:'));
      expect(m.compose(PromptId.textTutorExplain, pair: pair), contains('今日はいい天気ですね'));
      expect(m.compose(PromptId.customDrillWord, pair: pair), contains('kana and kanji only'));
    }

    // Japanese as NATIVE language gets no Japanese target rules.
    expect(m.compose(PromptId.master, pair: jaEn), isNot(contains('kana and kanji')));
    expect(m.compose(PromptId.explain, pair: jaEn), isNot(contains('For Japanese:')));
    expect(m.compose(PromptId.correct, pair: jaEn), isNot(contains('Romaji inside Japanese text')));
    expect(m.compose(PromptId.wordLookup, pair: jaEn), isNot(contains('JAPANESE READINGS')));
  });

  test('explain enforces the native language and keeps romanization JP-only',
      () {
    const frRu = LanguagePair(target: 'ru', native_: 'fr');
    const enJa = LanguagePair(target: 'ja', native_: 'en');
    final fr = m.compose(PromptId.explain, pair: frRu);
    expect(fr, contains('Never answer in English unless French is English'));
    expect(fr, contains('Écris toute l\'explication uniquement en français'));
    expect(fr, contains('Never use angle brackets'));
    expect(fr, isNot(contains('romanizations')));

    final ja = m.compose(PromptId.explain, pair: enJa);
    expect(ja, contains('For Japanese:'));
    expect(ja, contains('Never add romaji, furigana'));
    expect(ja, contains('Write the entire explanation only in English'));
    expect(ja, isNot(contains('Écris toute')));
  });

  test('brand-new en-uk pair works out of the box with no Japanese leakage', () {
    const enUk = LanguagePair(target: 'uk', native_: 'en');
    for (final id in PromptId.values) {
      final text = m.compose(id, pair: enUk);
      expect(text, contains('Ukrainian'), reason: id.name);
      expect(text, isNot(contains('Japanese')), reason: id.name);
      // No Japanese target-language injection leaks into a Ukrainian prompt.
      expect(text, isNot(contains('JAPANESE READINGS:')), reason: id.name);
      expect(text, isNot(contains('kana and kanji only')), reason: id.name);
    }
    final master = m.compose(
      PromptId.master,
      pair: enUk,
      levelText: 'LEVEL X',
      personalityText: 'PERSONA Y',
    );
    expect(master, contains('LEVEL X'));
    expect(master, contains('PERSONA Y'));
  });

  test('TextTutor and CustomDrill call-time slots fill for all key pairs', () {
    const pairs = [
      LanguagePair(target: 'ja', native_: 'en'),
      LanguagePair(target: 'en', native_: 'ja'),
      LanguagePair(target: 'uk', native_: 'en'),
      LanguagePair(target: 'es', native_: 'ru'),
    ];
    for (final pair in pairs) {
      final nativeName = LanguagePair.nameOf(pair.native_);
      final targetName = LanguagePair.nameOf(pair.target);
      final ja = pair.target == 'ja';

      final chat = fillTextTutorPrompt(
        m.compose(PromptId.textTutorChat, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        chunk: 'CHUNK',
        msg: 'QUESTION',
      );
      expect(chat, contains(nativeName));
      expect(chat, contains(targetName));
      expect(chat.contains('{target}'), isFalse);
      expect(chat.contains('{native}'), isFalse);
      expect(chat.contains('{chunk}'), isFalse);
      expect(chat.contains('{msg}'), isFalse);

      final translate = fillTextTutorPrompt(
        m.compose(PromptId.textTutorTranslate, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        msg: 'CHUNK',
      );
      expect(translate.contains('{msg}'), isFalse);
      expect(translate.contains('No romaji'), ja ? isTrue : isFalse);

      final explain = fillTextTutorPrompt(
        m.compose(PromptId.textTutorExplain, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        msg: 'CHUNK',
      );
      expect(explain.contains('{msg}'), isFalse);
      expect(explain.contains('今日はいい天気ですね'), ja ? isTrue : isFalse);

      final word = fillCustomDrillWordPrompt(
        m.compose(PromptId.customDrillWord, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        nativeCode: pair.native_,
        topic: 'food',
        level: 'easy',
        count: 6,
      );
      expect(word.contains('{topic}'), isFalse);
      expect(word.contains('{count}'), isFalse);
      expect(word.contains('{native}'), isFalse);
      expect(word.contains('{target}'), isFalse);
      expect(word.contains('kana and kanji only'), ja ? isTrue : isFalse);
      expect(word.contains('{word_line_format}'), isFalse);
      expect(word.contains('{level_rules}'), isFalse);

      final sentence = fillCustomDrillSentencePrompt(
        m.compose(PromptId.customDrillSentence, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        nativeCode: pair.native_,
        topic: 'food',
        level: 'easy',
        words: 'a, b',
        count: 4,
      );
      expect(sentence.contains('{topic}'), isFalse);
      expect(sentence.contains('{words}'), isFalse);
      expect(sentence, contains('natural'));
      expect(sentence.contains('{avoid_block}'), isFalse);
      expect(sentence.contains('{words_block}'), isFalse);
      expect(sentence.contains('{level_rules}'), isFalse);
      expect(sentence, contains('LEVEL: NORMAL'));

      final dialogue = fillCustomDrillDialoguePrompt(
        m.compose(PromptId.customDrillDialogue, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        nativeCode: pair.native_,
        topic: 'food',
        level: 'easy',
        words: 'a, b',
        count: 4,
      );
      expect(dialogue.contains('{topic}'), isFalse);

      final story = fillCustomDrillStoryPrompt(
        m.compose(PromptId.customDrillStory, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        nativeCode: pair.native_,
        topic: 'food',
        level: 'easy',
        words: 'a, b',
        count: 3,
      );
      expect(story.contains('{topic}'), isFalse);

      final conj = fillCustomDrillConjugationPrompt(
        m.compose(PromptId.customDrillConjugation, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        targetCode: pair.target,
        nativeCode: pair.native_,
        topic: 'food',
        level: 'easy',
        words: 'a, b',
        count: 2,
      );
      expect(conj.contains('{words}'), isFalse);
      expect(conj.contains('kana and kanji only'), ja ? isTrue : isFalse);

      final course = fillCustomDrillCoursePrompt(
        m.compose(PromptId.customDrillCourse, pair: pair),
        nativeLanguage: nativeName,
        targetLanguage: targetName,
        topic: 'food',
        level: 'easy',
        count: 4,
      );
      expect(course.contains('{topic}'), isFalse);
      expect(course.contains('{count}'), isFalse);
    }
  });

  test('level prompt tools compose distinct rules and scoped injections', () {
    final pm = PromptManager('');
    const enJa = LanguagePair(target: 'ja', native_: 'en');
    const enUk = LanguagePair(target: 'uk', native_: 'en');
    expect(
      pm.compose(PromptId.customDrillLevelBeginner, pair: enJa),
      contains('LEVEL: BEGINNER'),
    );
    expect(
      pm.compose(PromptId.customDrillLevelBeginner, pair: enJa),
      contains('です/ます'),
    );
    expect(
      pm.compose(PromptId.customDrillLevelBeginner, pair: enUk),
      isNot(contains('Japanese')),
    );
    expect(
      pm.compose(PromptId.customDrillLevelNormal, pair: enJa),
      contains('LEVEL: NORMAL'),
    );
    expect(
      pm.compose(PromptId.customDrillLevelIntermediate, pair: enJa),
      contains('LEVEL: INTERMEDIATE'),
    );
    expect(
      pm.compose(PromptId.customDrillLevelAdvanced, pair: enJa),
      contains('LEVEL: ADVANCED'),
    );
    // Old level id still resolves to the renamed normal rules for helpers.
    expect(customDrillLevelRulesFor('easy'), contains('LEVEL: NORMAL'));
    expect(
      customDrillLevelRulesFor('intermediate'),
      contains('LEVEL: INTERMEDIATE'),
    );
    // Beginner dialogue/story get their simple pattern only in their own tool.
    final beginnerSentence = fillCustomDrillSentencePrompt(
      pm.compose(PromptId.customDrillSentence, pair: enJa),
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'manga',
      level: 'beginner',
      levelRules: pm.compose(PromptId.customDrillLevelBeginner, pair: enJa),
      words: '',
      count: 3,
    );
    expect(beginnerSentence, contains('LEVEL: BEGINNER'));
    expect(beginnerSentence, isNot(contains('Simple dialogue pattern')));
    final beginnerDialogue = fillCustomDrillDialoguePrompt(
      pm.compose(PromptId.customDrillDialogue, pair: enJa),
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'manga',
      level: 'beginner',
      levelRules: pm.compose(PromptId.customDrillLevelBeginner, pair: enJa),
      words: '',
      count: 3,
    );
    expect(beginnerDialogue, contains('Simple dialogue pattern'));
    expect(beginnerDialogue.contains('{tool_rules}'), isFalse);
    expect(beginnerDialogue.contains('{target}'), isFalse);
    final beginnerStory = fillCustomDrillStoryPrompt(
      pm.compose(PromptId.customDrillStory, pair: enJa),
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'manga',
      level: 'beginner',
      levelRules: pm.compose(PromptId.customDrillLevelBeginner, pair: enJa),
      words: '',
      count: 3,
    );
    expect(beginnerStory, contains('Simple story pattern'));
    expect(beginnerSentence.contains('{tool_rules}'), isFalse);
  });
}
