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

/// Japanese-only rules for the word-list tool (injected only for target=ja).
const String customDrillJapaneseWordRules =
    '- Japanese word: kana and kanji only, never romaji.\n'
    '- Reading: kana only (hiragana or katakana), never romaji.';

/// Japanese-only rules for the sentence tool: script, politeness, and one
/// token per word/particle so word-order drills have clean word tiles.
const String customDrillJapaneseSentenceRules = '''Rules for Japanese tokens:
- Use kana and kanji only, never romaji.
- Use simple polite forms. Never put a dictionary-form verb directly before です; use its ます form (感動します, not 感動するです).
- Write each word as its own token. Write each particle (は, が, を, に, で, と, も, の, へ, や) as a separate token. Do not glue a particle to the word before it.
- Joining the tokens without spaces equals the Japanese sentence.''';

const String customDrillJapaneseWordExample =
    'Example: [["水","みず","water","noun"]]';

const String customDrillJapaneseSentenceExample = '''Example:
私 / は / 水 / を / 飲みます / 。 ||| I drink water.''';

/// Tool 1 — small word-list generator. Four fields (word, reading,
/// translation, part of speech) so the meaning is a genuine translation and
/// not the reading/romaji, and so intro cards can show the reading.
const String customDrillWordPrompt = '''You are a native {target} speaker helping a learner who speaks {native} prepare for a real conversation about "{topic}".
Choose {count} {target} words or short phrases that would help them join that conversation and sound informed. Include specific people, objects, actions or opinions — not generic words that could fit any topic — and never use the topic word itself.
{avoid_block}
Output ONLY a JSON array. Each item has 4 strings: [{target} word, reading, {native} translation, part of speech].
Part of speech: noun, verb, adjective, adverb, or expression.
Write the word in {target} and the translation in {native} only. The translation must be a real {native} meaning — never the word itself, its reading, or a transliteration.
The reading field is a pronunciation or reading guide (it may repeat the word).
{script_rules}
No duplicates, no extra text, no markdown fences.
{example}''';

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
<{target} message with " / " between natural words> ||| <{native} translation>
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
  List<String> avoidWords = const [],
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
  final filled = template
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
  final avoided = avoidSentences
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final avoidBlock = avoided.isEmpty
      ? ''
      : 'Do not reuse these earlier sentences:\n'
            '${avoided.map((s) => '- $s').join('\n')}';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{level}', level)
      .replaceAll('{count}', '$count')
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll('{context_block}', contextBlock)
      .replaceAll('{avoid_block}', avoidBlock)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{words}', words).replaceAll('{topic}', topic);
}
