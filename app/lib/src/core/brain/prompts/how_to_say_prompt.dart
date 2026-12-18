// Universal prompts for the "How to say that" tool.
//
// The learner knows WHAT they want to say in their native language but not HOW
// to say it in the language they are learning. Two INDEPENDENT calls back to
// back: first translate the phrase, then explain that translation. Each call
// has its own prompt and its own slot values, so nothing about the conversation
// is involved.
//
// Like word_lookup_prompt.dart — and unlike master/suggest/translate/explain —
// these prompts do NOT live in a language pack. They work for every pair,
// including user-created ones, out of the box. Deliberately NOT in prompts.dart:
// that file's consts are hash-tracked into each pack's references/*.md, and a
// universal prompt must never be seeded into a per-pair file.
library;

/// First call: native phrase → target language, with no explanation attached.
const String howToSayTranslatePrompt = '''You translate ONE short phrase from {native} into {target}. The learner knows what they want to say in {native} and needs the {target} wording. There is no conversation and no context beyond the phrase.

Phrase in {native}: {phrase}

Reply with ONLY the natural {target} translation of that phrase.
- One line, no quotes, no notes, no romanisation, no literal gloss, no alternatives.
- Use everyday wording a competent {target} speaker would actually say in this situation. Keep it under 120 characters.
- Preserve names and numbers. Match the phrase's register: casual when the phrase is casual, polite when it is polite.
- Do not answer the phrase, do not explain it, do not add a second option.
- Even when a word-for-word rendering is impossible, give the closest natural {target} equivalent.''';

/// Second call: explain the translation from the first call, in the native
/// language, part by part. Never ask the model to translate again here.
const String howToSayExplainPrompt = '''You explain ONE {target} translation of a {native} phrase to a learner who speaks {native}. There is no conversation and no context beyond these two lines. Reply in {native} only.

Original phrase in {native}: {phrase}
Translation in {target}: {translation}

Explain how this {target} translation works, so the learner understands how its parts fit together:
- Break the translation into its meaningful parts (words, particles, endings, word order) and say what each part contributes.
- Write every explanation in {native}. Short {target} fragments may be quoted, but never explain in a third language.
- Keep it compact: at most 5 short lines, under 500 characters in total.
- Plain text only: no JSON, no numbering, no extra translation, no commentary about these rules.
- If a part has no useful explanation, leave it out rather than inventing one.''';

/// Fills every slot in one place so a caller cannot forget one and send a
/// literal `{native}` / `{target}` / `{phrase}` to the model. [phrase] and
/// [translation] are replaced LAST, so user text containing braces is inserted
/// verbatim and never interpreted as another slot.
String fillHowToSayPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  required String phrase,
  String translation = '',
}) => template
    .replaceAll('{native}', nativeLanguage)
    .replaceAll('{target}', targetLanguage)
    .replaceAll('{phrase}', phrase)
    .replaceAll('{translation}', translation);
