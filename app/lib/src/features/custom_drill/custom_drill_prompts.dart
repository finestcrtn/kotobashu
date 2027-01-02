// Universal prompts for the CustomDrill content tools.
//
// Every language pair is driven through {native}/{target} slots; only
// pair-specific bits (Japanese script/token rules and the English→Japanese
// worked example) are injected for the active pair, same design as TextTutor.
//
// Prompt style was measured on the small local model (Gemma 4 E2B) across
// topics: the role/scenario framing below produced specific topic vocabulary
// and conversational sentences instead of generic "I like {topic}" lines, and
// asking for separate reading + translation fields stopped romaji from being
// returned as the translation.
library;

import '../../core/prompts/prompt_system.dart';

/// Japanese-only rules for the word-list tool (injected only for target=ja).
const String customDrillJapaneseWordRules =
    '- Japanese word: kana and kanji only, never romaji.\n'
    '- Reading: kana only (hiragana or katakana), never romaji.\n'
    '- Use exactly four fields per line: word | reading in kana | translation | part of speech.';

/// Japanese-only rules for the sentence tool: script, politeness, and one
/// token per word/particle so word-order drills have clean word tiles.
const String customDrillJapaneseSentenceRules = '''Rules for Japanese tokens:
- Use kana and kanji only, never romaji.
- Use simple polite forms. Never put a dictionary-form verb directly before です; use its ます form (感動します, not 感動するです).
- Write each word as its own token. Write each particle (は, が, を, に, で, と, も, の, へ, や) as a separate token. Do not glue a particle to the word before it.
- Separate the tokens on the target side with " / " so the line can be split into word tiles.
- Target format example: 私 / は / 水 / を / 飲みます / 。 Put " ||| " after the final punctuation and then the translation. Never use " / " as the separator between the Japanese line and its translation.
- Joining the tokens without spaces equals the Japanese sentence.
- End every sentence with a punctuation token (。 or ？).''';

const String customDrillJapaneseWordExample =
    'Example: [["水","みず","water","noun"]]';

const String customDrillJapaneseSentenceExample = '''Example:
私 / は / 水 / を / 飲みます / 。 ||| I drink water.''';

/// Japanese-only rules for the conjugation tool.
const String customDrillJapaneseConjugationRules =
    '- Write the conjugated form in kana and kanji only, never romaji.\n'
    '- Use a common polite form a beginner can use in conversation.';

const String customDrillJapaneseConjugationExample =
    'Example: [["食べる","食べます","polite present","to eat"]]';

/// Tool 1 — small word-list generator. Plain text lines (no JSON) so the
/// small model spends its effort on accurate translations instead of syntax.
/// The Japanese-only rules add the kana reading field.
const String customDrillWordPrompt = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} useful {target} words or short phrases for that conversation. Include specific people, objects, actions and opinions — not generic filler — and never use the topic word itself.
Prefer single words or very short phrases (1–3 words). Never write full sentences or clauses. For verbs, give the dictionary/base form (infinitive), not a conjugated sentence.
Include a mix of parts of speech: 2–3 nouns, at least 1 verb and 1–2 adjectives/adverbs/expressions.
{avoid_block}
Write one entry per line as simple plain text — no JSON, no quotes, no markdown:
{word_line_format}
Part of speech: noun, verb, adjective, adverb, or expression.
The translation must be the real, accurate {native} meaning of that exact {target} word or phrase — never a different word, never a reading, never a transliteration, and never mixed with {target} words.
{script_rules}
No duplicates. Write only the lines, no numbering, no extra text.''';

/// Tool 2 — sentence generator. Takes the word list from tool 1 and writes
/// short conversational sentences with pre-tokenized target words.
const String customDrillSentencePrompt = '''Imagine a {target}-speaking friend is texting a learner who speaks {native} about "{topic}" ({level} level). Write exactly {count} short {target} messages they might send in that conversation:
- one sharing a specific detail or experience
- one asking the learner's opinion or a question
- one recommending or suggesting something
- one reacting with an opinion
Use these {target} words as much as possible: {words}
{context_block}
{avoid_block}
Make every message specific to "{topic}" — mention real details, people, things, actions, places or opinions. Avoid generic lines like "I like {topic}", "{topic} is interesting" or other empty praise such as "is amazing/fun". Each message must contain at least one word from the list. Do not repeat the same message pattern.
Keep every message short and natural with simple beginner grammar: one verb per sentence, no long clauses. The {native} translation must mean exactly the same as the {target} message.
Write each message on ONE line with two parts separated by " ||| ":
<{target} {target_format}> ||| <{native} translation>
Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.
Write the {native} translation in {native} only. Write natural complete {target} sentences.
{script_rules}
No numbering, no extra text, no explanation.
{example}''';

/// Tool 3 — short dialogue for dialogue-completion drills.
const String customDrillDialoguePrompt = '''Imagine two {target}-speaking friends are chatting about "{topic}" ({level} level), for a learner who speaks {native}. Write exactly {count} short messages as ONE connected conversation in one specific moment:
1. A: start with a concrete question or comment about a specific part of "{topic}".
2. B: answer line 1 directly with a specific detail, experience or opinion — if A asked a question, answer that exact question with a concrete fact, not a new subject.
3. A: react to line 2, then ask a natural follow-up about what B just said or add a related detail.
4. B: respond directly to line 3 with a concrete suggestion, plan or feeling.
Each line must make sense only after reading the previous line; never write four separate example sentences or empty replies like "That is good".
Use 2–4 of these {target} words naturally; do not force every word: {words}
{avoid_block}
Short simple beginner grammar, one main verb per line, normal punctuation, exact {native} translation.
Write each line on ONE line:
A: <{target} {target_format}> ||| <exact {native} translation>
B: ...
Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.
Write the {native} translation in {native} only. Write natural complete {target} sentences.
{script_rules}
No extra text, no numbering.
{example}''';

/// Tool 4 — very short story for story reading/fill drills.
const String customDrillStoryPrompt = '''Write exactly {count} lines of a first-person {target} mini-story about a real-feeling experience with "{topic}" ({level} level) for a {native} speaker.
Start by naming a time or place, continue with the main event using 2–3 words from the bank, and end with the result or a feeling.
Use 2–4 of these {target} words naturally; do not force every word: {words}
{avoid_block}
One continuous story, not disconnected sentences or fragments. Every line must be a complete, natural {target} sentence with a subject and a verb. Short simple beginner grammar, normal punctuation, exact {native} translation.
Format each line on ONE line: <{target} {target_format}> ||| <exact {native} translation>
Every line MUST contain " ||| " between the {target} text and the {native} translation — never put the translation on a separate line.
Write the {native} translation in {native} only.
{script_rules}
No extra text, no numbering.
{example}''';

/// Tool 5 — conjugated forms for the conjugation drill.
const String customDrillConjugationPrompt =
    '''You are a {target} teacher helping a learner who speaks {native}.
For each {target} verb below, give one common conjugated form a beginner would use in conversation, plus a short grammar label.
Verbs: {words}
{avoid_block}
Output ONLY a JSON array. Each item has 4 strings: [dictionary verb, conjugated form, grammar label in {native}, {native} meaning].
The conjugated form must be different from the dictionary form. Write both forms in {target} script only, never a transliteration.
{script_rules}
No extra text, no markdown fences.
{example}''';

/// Tool 0 — course outline: concrete, ordered lesson subtopics for one course.
const String customDrillCoursePrompt = '''You are designing a sequential {target} course for a learner who speaks {native}.
Course topic: "{topic}" ({level} level).
Suggest {count} distinct lesson subtopics that belong in this course, ordered from concrete basics to richer conversation situations.
Rules:
- Each subtopic is a short NOUN PHRASE in {native} (1-4 words) naming an area of the topic, such as people, places, objects, activities or situations.
- Never write full sentences, commands or opinions like "I like...", "Watch...", "Good story".
- Cover different aspects of "{topic}", not four near-identical examples; never use "{topic}" itself or generic filler like "Introduction" or "Review".
Output ONLY a JSON array of {count} strings.
No numbering, no extra text, no markdown fences.''';

/// Fills a grammar-mode prompt. [topic] is inserted last so braces in a
/// user-typed grammar topic cannot collide with a placeholder.
String fillCustomDrillGrammarPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String topic,
  required int count,
  String avoidBlock = '',
}) {
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{count}', '$count')
      .replaceAll('{avoid_block}', avoidBlock)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{topic}', topic);
}

/// Fills the course-outline prompt.
String fillCustomDrillCoursePrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String topic,
  required String level,
  required int count,
}) {
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{topic}', topic);
}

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
  List<String> avoidWords = const [],
  String? levelRules,
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  final rules = japanese ? customDrillJapaneseWordRules : '';
  final example = japanese && englishNative
      ? customDrillJapaneseWordExample
      : '';
  final avoided = avoidWords
      .map((w) => w.trim())
      .where((w) => w.isNotEmpty)
      .toList();
  final avoidBlock = avoided.isEmpty
      ? ''
      : 'Do not repeat these words or phrases: ${avoided.join('、')}.';
  final lineFormat = japanese
      ? '{target} word | reading in hiragana | {native} translation | part of speech'
      : '{target} word | {native} translation | part of speech';
  final filled = template
      .replaceAll('{level_rules}', levelRules ?? customDrillLevelRulesFor(level))
      .replaceAll('{word_line_format}', lineFormat)
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll('{avoid_block}', avoidBlock)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{topic}', topic);
}

/// Fills the sentence prompt. The vocabulary list, optional card context,
/// avoid list and topic are inserted last.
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
  List<String> avoidSentences = const [],
  String? levelRules,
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
      : 'The learner saved these $targetLanguage sentences from their cards '
            '(reuse or adapt one when natural):\n'
            '${contexts.map((s) => '- $s').join('\n')}';
  return _fillLinePrompt(
    template,
    nativeLanguage: nativeLanguage,
    targetLanguage: targetLanguage,
    topic: topic,
    level: level,
    words: words,
    count: count,
    rules: rules,
    example: example,
    contextBlock: contextBlock,
    avoidSentences: avoidSentences,
    targetFormat: japanese ? 'words separated by " / "' : 'sentence',
    levelRules: levelRules,
  );
}

/// Fills the dialogue prompt (same placeholders as the sentence tool, with
/// card context removed and the lesson's avoid list kept).
String fillCustomDrillDialoguePrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String targetCode,
  required String nativeCode,
  required String topic,
  required String level,
  required String words,
  required int count,
  List<String> avoidSentences = const [],
  String? levelRules,
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  return _fillLinePrompt(
    template,
    nativeLanguage: nativeLanguage,
    targetLanguage: targetLanguage,
    topic: topic,
    level: level,
    words: words,
    count: count,
    rules: japanese ? customDrillJapaneseSentenceRules : '',
    example: japanese && englishNative
        ? customDrillJapaneseSentenceExample
        : '',
    contextBlock: '',
    avoidSentences: avoidSentences,
    targetFormat: japanese ? 'words separated by " / "' : 'sentence',
    levelRules: levelRules,
    toolRules: customDrillDialoguePatternFor(level),
  );
}

/// Fills the story prompt.
String fillCustomDrillStoryPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String targetCode,
  required String nativeCode,
  required String topic,
  required String level,
  required String words,
  required int count,
  List<String> avoidSentences = const [],
  String? levelRules,
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  return _fillLinePrompt(
    template,
    nativeLanguage: nativeLanguage,
    targetLanguage: targetLanguage,
    topic: topic,
    level: level,
    words: words,
    count: count,
    rules: japanese ? customDrillJapaneseSentenceRules : '',
    example: japanese && englishNative
        ? customDrillJapaneseSentenceExample
        : '',
    contextBlock: '',
    avoidSentences: avoidSentences,
    targetFormat: japanese ? 'words separated by " / "' : 'sentence',
    levelRules: levelRules,
    toolRules: customDrillStoryPatternFor(level),
  );
}

/// Fills the conjugation prompt. Japanese script rules/example are injected
/// only for the Japanese target (example only for Japanese→English).
String fillCustomDrillConjugationPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String targetCode,
  required String nativeCode,
  required String topic,
  required String level,
  required String words,
  required int count,
  List<String> avoidWords = const [],
}) {
  final japanese = targetCode.trim().toLowerCase() == 'ja';
  final englishNative = nativeCode.trim().toLowerCase() == 'en';
  final rules = japanese ? customDrillJapaneseConjugationRules : '';
  final example = japanese && englishNative
      ? customDrillJapaneseConjugationExample
      : '';
  final avoided = avoidWords
      .map((w) => w.trim())
      .where((w) => w.isNotEmpty)
      .toList();
  final avoidBlock = avoided.isEmpty
      ? ''
      : 'Do not repeat these words or phrases: ${avoided.join('、')}.';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll('{avoid_block}', avoidBlock)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{words}', words).replaceAll('{topic}', topic);
}

String _fillLinePrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String topic,
  required String level,
  required String words,
  required int count,
  required String rules,
  required String example,
  required String contextBlock,
  required List<String> avoidSentences,
  String targetFormat = 'sentence',
  String? levelRules,
  String toolRules = '',
}) {
  final avoided = avoidSentences
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final avoidBlock = avoided.isEmpty
      ? ''
      : 'Do not reuse these earlier sentences (do not copy or lightly rephrase them — write completely new lines with different details):\n'
            '${avoided.map((s) => '- $s').join('\n')}';
  final cleanWords = words.trim();
  final wordsBlock = cleanWords.isEmpty
      ? ''
      : 'The learner\'s saved words for this lesson are:\n'
            '${cleanWords.split(RegExp(r'[\n,、]+')).map((w) => w.trim()).where((w) => w.isNotEmpty).map((w) => '- $w').join('\n')}\n'
            'Use at least half of these words across your lines, using the exact word or a natural conjugated/inflected form. '
            'Write about everyday situations where these words naturally belong, not about cards, lists or studying.';
  final filled = template
      .replaceAll('{tool_rules}', toolRules)
      .replaceAll('{level_rules}', levelRules ?? customDrillLevelRulesFor(level))
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll('{words_block}', wordsBlock)
      .replaceAll('{context_block}', contextBlock)
      .replaceAll('{avoid_block}', avoidBlock)
      .replaceAll('{target_format}', targetFormat)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{words}', words).replaceAll('{topic}', topic);
}
