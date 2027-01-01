import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_prompts.dart';

void main() {
  test('word prompt is universal and injects Japanese rules only for ja', () {
    final jp = fillCustomDrillWordPrompt(
      customDrillWordPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'sport',
      level: 'easy',
      count: 6,
    );
    expect(jp, contains('Japanese'));
    expect(jp, contains('English'));
    expect(jp, contains('sport'));
    expect(jp, contains('kana and kanji only'));
    expect(
      jp,
      contains(
        'Japanese word | reading in hiragana | English translation | part of speech',
      ),
    );
    expect(jp, contains('simple plain text'));
    expect(jp, isNot(contains('Output ONLY a JSON array')));
    expect(jp, isNot(contains('{target}')));
    expect(jp, isNot(contains('{native}')));
    expect(jp, isNot(contains('{topic}')));
    expect(jp, isNot(contains('{script_rules}')));
    expect(jp, isNot(contains('{word_line_format}')));

    final es = fillCustomDrillWordPrompt(
      customDrillWordPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Spanish',
      targetCode: 'es',
      nativeCode: 'en',
      topic: 'sport',
      level: 'easy',
      count: 6,
    );
    expect(es, contains('Spanish'));
    expect(es, contains('Spanish word | English translation | part of speech'));
    expect(es, isNot(contains('reading in hiragana')));
    expect(es, isNot(contains('kana and kanji')));
    expect(es, isNot(contains('水')));
    expect(es, isNot(contains('{script_rules}')));
    expect(es, isNot(contains('{example}')));
    expect(es, isNot(contains('{word_line_format}')));
  });

  test('sentence prompt injects Japanese token rules only for ja', () {
    final jp = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'food',
      level: 'normal',
      words: '水、パン',
      count: 4,
    );
    expect(jp, contains('水、パン'));
    expect(jp, contains('particle'));
    expect(jp, contains('polite forms'));
    expect(jp, contains('Never put a dictionary-form verb directly before です'));
    expect(jp, contains('私 / は / 水 / を / 飲みます / 。'));
    expect(jp, isNot(contains('{words}')));
    expect(jp, isNot(contains('{topic}')));

    final fr = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'French',
      targetCode: 'fr',
      nativeCode: 'en',
      topic: 'food',
      level: 'normal',
      words: 'eau, pain',
      count: 4,
    );
    expect(fr, contains('French'));
    expect(fr, contains('eau, pain'));
    expect(fr, isNot(contains('particle')));
    expect(fr, isNot(contains('です')));
    expect(RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(fr), isFalse);
  });

  test('a Japanese target without an English native gets rules but no English example', () {
    final ru = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'Russian',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'ru',
      topic: 'travel',
      level: 'easy',
      words: '旅行',
      count: 4,
    );
    expect(ru, contains('Rules for Japanese tokens'));
    expect(ru, isNot(contains('I drink water')));
  });

  test('weird topic braces are inserted last and stay verbatim', () {
    final out = fillCustomDrillWordPrompt(
      customDrillWordPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'sport {weird}',
      level: 'easy',
      count: 6,
    );
    expect(out, contains('sport {weird}'));
  });

  test('sentence prompt includes card contexts only when provided', () {
    final plain = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'Your cards',
      level: 'easy',
      words: '水、パン',
      count: 4,
    );
    expect(plain, isNot(contains('saved these Japanese sentences')));

    final withContext = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'Your cards',
      level: 'easy',
      words: '水、パン',
      count: 4,
      contextSentences: const ['私は水を飲みます。', 'パンを食べます。', '   '],
    );
    expect(withContext, contains('saved these Japanese sentences'));
    expect(withContext, contains('- 私は水を飲みます。'));
    expect(withContext, contains('- パンを食べます。'));
    expect(withContext, isNot(contains('{context_block}')));
    expect(withContext, contains('Rules for Japanese tokens'));
  });

  test('dialogue and story prompts stay universal and gate Japanese rules', () {
    final jpDialogue = fillCustomDrillDialoguePrompt(
      customDrillDialoguePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'cooking',
      level: 'easy',
      words: '包丁、レシピ',
      count: 4,
      avoidSentences: const ['包丁を使います。'],
    );
    expect(jpDialogue, contains('Japanese'));
    expect(jpDialogue, contains('包丁、レシピ'));
    expect(jpDialogue, contains('A:'));
    expect(jpDialogue, contains('Rules for Japanese tokens'));
    expect(jpDialogue, contains('Do not reuse these earlier sentences'));
    expect(jpDialogue, isNot(contains('{words}')));
    expect(jpDialogue, isNot(contains('{topic}')));

    final esStory = fillCustomDrillStoryPrompt(
      customDrillStoryPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Spanish',
      targetCode: 'es',
      nativeCode: 'en',
      topic: 'cooking',
      level: 'easy',
      words: 'cuchillo, receta',
      count: 3,
    );
    expect(esStory, contains('Spanish'));
    expect(esStory, contains('cuchillo, receta'));
    expect(esStory, isNot(contains('Rules for Japanese tokens')));
    expect(esStory, isNot(contains('私')));
    expect(RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(esStory), isFalse);
  });

  test('conjugation prompt gates Japanese rules and example by pair', () {
    final jp = fillCustomDrillConjugationPrompt(
      customDrillConjugationPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'food',
      level: 'easy',
      words: '食べる、飲む',
      count: 2,
    );
    expect(jp, contains('食べる、飲む'));
    expect(jp, contains('kana and kanji only'));
    expect(jp, contains('食べます'));

    final fr = fillCustomDrillConjugationPrompt(
      customDrillConjugationPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'French',
      targetCode: 'fr',
      nativeCode: 'en',
      topic: 'food',
      level: 'easy',
      words: 'manger, boire',
      count: 2,
    );
    expect(fr, contains('manger, boire'));
    expect(fr, isNot(contains('kana and kanji')));
    expect(fr, isNot(contains('食べます')));
    expect(RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(fr), isFalse);
  });

  test('evaluated prompts ask for POS mix and natural bank usage', () {
    final word = fillCustomDrillWordPrompt(
      customDrillWordPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'cooking',
      level: 'easy',
      count: 6,
    );
    expect(word, contains('2–3 nouns, at least 1 verb'));

    final dialogue = fillCustomDrillDialoguePrompt(
      customDrillDialoguePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'cooking',
      level: 'easy',
      words: '包丁、レシピ',
      count: 4,
    );
    expect(dialogue, contains('ONE connected conversation'));
    expect(dialogue, contains('do not force every word'));

    final story = fillCustomDrillStoryPrompt(
      customDrillStoryPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'cooking',
      level: 'easy',
      words: '包丁、レシピ',
      count: 3,
    );
    expect(story, contains('One continuous story'));
    expect(story, contains('do not force every word'));
  });

  test('avoid blocks appear only when provided', () {
    final word = fillCustomDrillWordPrompt(
      customDrillWordPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'anime',
      level: 'easy',
      count: 3,
      avoidWords: const ['アニメ', '主人公'],
    );
    expect(word, contains('Do not repeat these words or phrases: アニメ、主人公.'));
    expect(word, isNot(contains('{avoid_block}')));

    final sentence = fillCustomDrillSentencePrompt(
      customDrillSentencePrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
      nativeCode: 'en',
      topic: 'anime',
      level: 'easy',
      words: '声優、作画',
      count: 4,
      avoidSentences: const ['アニメを見ます。'],
    );
    expect(sentence, contains('Do not reuse these earlier sentences'));
    expect(sentence, contains('- アニメを見ます。'));
    expect(sentence, isNot(contains('{avoid_block}')));
  });
}
