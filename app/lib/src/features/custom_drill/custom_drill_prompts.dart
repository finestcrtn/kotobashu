// Universal prompts for the CustomDrill content tools.
//
// Same design as TextTutor's universal prompts: every language pair is driven
// through {native}/{target} slots, and pair-specific rules/examples are only
// injected for the active pair. Japanese-only script/token rules and the
// worked example are injected only when the target is Japanese (the example
// with English gloss only for an English native speaker).
library;

/// Japanese-only rules for the word-list tool. Injected only for a Japanese
/// target; other pairs rely on the universal rules alone.
const String customDrillJapaneseWordRules =
    '- Write Japanese in kana and kanji only, never romaji.';

/// Japanese-only rules for the sentence tool: script, politeness, and one
/// token per word/particle so the word-order drill has clean tiles.
const String customDrillJapaneseSentenceRules = '''Rules for Japanese tokens:
- Use kana and kanji only, never romaji.
- Use simple polite です/ます forms.
- Write each word as its own token. Write each particle (は, が, を, に, で, と, も, の, へ, や) as a separate token. Do not glue a particle to the word before it.
- Joining the tokens without spaces equals the Japanese sentence.''';

const String customDrillJapaneseWordExample = 'Example: [["水","water","noun"]]';

const String customDrillJapaneseSentenceExample = '''Example:
私 / は / 水 / を / 飲みます / 。 ||| I drink water.''';

/// Tool 1 — small word-list generator. Outputs a short JSON array so the
/// word list is the single source of truth for pairs, multiple choice,
/// distractors and cloze.
const String customDrillWordPrompt = '''You create a {target} vocabulary list for an {native} speaker about the topic "{topic}" ({level} level).
Write exactly {count} useful {target} words or short phrases about this topic.
Output ONLY a JSON array. Each item is an array of 3 strings: [{target} word, {native} meaning, part of speech].
Part of speech must be one of: noun, verb, adjective, adverb, expression.
Write the word in {target} only and the meaning in {native} only. Do not repeat words.
{script_rules}
No extra text, no markdown fences.
{example}''';

/// Tool 2 — sentence generator. Takes the word list from tool 1 and writes
/// short sentences with pre-tokenized target words, so word order, cloze and
/// sentence multiple choice all work without a separate tokenizer.
const String customDrillSentencePrompt = '''You write simple {target} example sentences for an {native} speaker about the topic "{topic}" ({level} level).
Use these {target} words as much as possible: {words}
{context_block}
Write exactly {count} short, natural {level} sentences. Each sentence must contain at least one word from the list. Do not repeat the same sentence pattern.
Write each sentence on ONE line with two parts separated by " ||| ":
<{target} sentence with " / " between natural words> ||| <{native} translation>
Write the {native} translation in {native} only. Join the word tokens to form the {target} sentence.
{script_rules}
No numbering, no extra text, no explanation.
{example}''';

/// Fills the word-list prompt. [topic] is inserted last so braces in a weird
/// user topic cannot collide with a placeholder.
String fillCustomDrillWordPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String targetCode,
  required String nativeCode,
  required String topic,
  required String level,
  required int count,
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  final rules = japanese ? customDrillJapaneseWordRules : '';
  final example = japanese && englishNative
      ? customDrillJapaneseWordExample
      : '';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{topic}', topic);
}

/// Fills the sentence prompt. The vocabulary list, optional card context and
/// topic are inserted last.
String fillCustomDrillSentencePrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String targetCode,
  required String nativeCode,
  required String topic,
  required String level,
  required String words,
  required int count,
  List<String> contextSentences = const [],
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  final rules = japanese ? customDrillJapaneseSentenceRules : '';
  final example = japanese && englishNative
      ? customDrillJapaneseSentenceExample
      : '';
  final contexts = contextSentences
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final contextBlock = contexts.isEmpty
      ? ''
      : 'The learner saved these sentences from their cards (reuse or adapt '
            'them when natural):\n${contexts.map((s) => '- $s').join('\n')}';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll('{context_block}', contextBlock)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{words}', words).replaceAll('{topic}', topic);
}
