// The universal tap-to-translate prompt (LLM lookup backend).
//
// Unlike master/suggest/explain, this prompt does NOT live in a language pack:
// it translates a single clicked word into whatever the current pair's native
// language is, so it works for every pair, including custom ones. The four
// slots are filled at call time from the active pair and the tapped bubble.
//
// Deliberately NOT in prompts.dart: that file's consts are hash-tracked into
// each pack's references/*.md, and a universal prompt must not be seeded into
// a per-pair file.
library;

/// Plain-text, line-structured output. No JSON: small local models drift out
/// of JSON far more often than out of three labelled lines.
const String wordLookupPrompt = '''You translate ONE clicked word using the sentence it came from. The learner tapped a word in a {target} sentence and wants its meaning in {native}. Reply in {native} only.

The sentence: {sentence}
The clicked word: {word}

Output exactly this shape, nothing else:
POS: <part of speech>
MEANING: <the translation that fits THIS sentence, with a short gloss if useful>
ALSO: <one distinct other sense, only if the word really has one>
ALSO: <another distinct sense, only if useful>

Example 1 — the context decides between two meanings:
Sentence: 銀行に行ってお金を下ろした。
Word: 銀行
POS: noun
MEANING: bank; a financial institution where you withdraw money
ALSO: banking firm

Example 2 — a false friend must not be copied into the native language:
Sentence: El banco está cerrado hoy.
Word: banco
POS: noun
MEANING: bank; a financial institution
ALSO: bench; a seat in a park, only in that context

Example 3 — a native word is not a lookup target:
Sentence: Я перевожу это предложение.
Word: перевожу
(none)

Example 4 — same-script native word, still not a lookup target:
Sentence: Hello, how are you today?
Word: hello
(none)

RULES, IN ORDER:
- FIRST, identify the language of the CLICKED WORD. If it is not {target} — including when it is already a {native} word — stop immediately and reply with exactly: (none). This rule overrides every rule below, including the one that asks for a MEANING line.
- A word written in a script that {target} does not use is never a lookup target.
- Give the meaning of the CLICKED WORD in this sentence, not a translation of the sentence. Never repeat the whole sentence back.
- Choose the sense that actually fits the sentence. If the obvious dictionary sense would be wrong here, use the contextual one and say why in a few words after a semicolon.
- Write the POS label in ENGLISH, always: noun, verb, adjective, adverb, particle, preposition, article, pronoun, conjunction, interjection. Omit the POS line only when you truly cannot tell.
- MEANING is required and must be in {native}. Keep it under 70 characters.
- Add at most ONE ALSO line, and only when you are CERTAIN it is a real sense of the SAME {target} word. Never borrow a sense of an identically spelled word in another language. When unsure, leave the ALSO line out entirely. Do not invent senses, do not list inflections, and do not list translations of other words in the sentence.
- Look-alike trap: when a {target} word is spelled like an English word, the {target} word does NOT inherit the English word's other meanings. Never list an English-only sense as ALSO, even if the spelling is identical.
- Never write the token (none) as a sense or anywhere except as the entire reply.
- Plain text only. No JSON, no quotes, no brackets, no numbering, no commentary, no notes about these rules.
- Keep the whole reply under 300 characters.''';

/// Japanese-only reading annotation. Appended to the universal prompt ONLY
/// when the active pair's target is Japanese — never for Spanish, German,
/// Korean or any other pair.
///
/// Real-model comparison (`tool/japanese_annotation_probe.dart`) on easy kanji,
/// multi-reading kanji and kana-only words found that a conditional
/// "annotate only kanji" instruction was ignored by the model: it emitted a
/// READING line for kana words too. Asking for the reading ALWAYS is reliable,
/// and the app-side cleanup (show it only when the headword contains kanji)
/// removes the redundant ruby. Hiragana was chosen over romaji because the
/// popup already renders kana readings as proper furigana with okurigana
/// splitting; romaji would show a flat Latin string above the whole word.
const String japaneseReadingInjector = '''

JAPANESE READINGS:
- Always add one extra line at the very end:
READING: <the reading of the clicked word in HIRAGANA>
- Write it even when the word is already kana. Never use romaji in READING.
- This is a pronunciation helper, not a translation. Keep the meaning in the native language.''';

/// Appends the Japanese annotation block only for a Japanese target.
String lookupPromptForTarget(String base, String targetCode) =>
    targetCode == 'ja' ? '$base$japaneseReadingInjector' : base;

/// Fills every slot. Kept in one place so a caller cannot forget one and leave
/// a literal `{native}` in a prompt sent to the model.
String fillWordLookupPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String sentence,
  required String word,
}) =>
    template
        .replaceAll('{native}', nativeLanguage)
        .replaceAll('{target}', targetLanguage)
        .replaceAll('{sentence}', sentence)
        .replaceAll('{word}', word);
