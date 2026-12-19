// Universal prompts for the TextTutor mini app.
//
// Like how_to_say_prompt.dart and unlike master/suggest/translate/explain in
// prompts.dart, these do NOT live in a language pack and are never seeded into
// references/<pack>/*.md. Every prompt carries {native}/{target} language-name
// slots, so every pair (shipped or custom) works automatically with no per-pair
// prompt files. The only target-specific addition is {script_rules}, which is
// filled with the Japanese no-romaji/no-parentheses rule ONLY when the target
// language is Japanese (other languages have no romaji, so they get nothing).
//
// The tutor prompt is the "master" prompt for a chunk conversation. The chunk
// itself is placed ONLY in the first user message, through {chunk}; follow-up
// questions send only {msg}. The model already has the first message in context,
// so the chunk never has to be repeated.
library;

/// Japanese-only script rules copied from the main app's master prompt. They
/// are injected through {script_rules} only when targetCode == 'ja'.
const String textTutorJapaneseScriptRules = '''
JAPANESE SCRIPT RULES (HARD RULES):
- When writing Japanese, use kana and kanji ONLY. NEVER add romaji, furigana, or "reading" helpers next to the text — not on the same line, not on a line below it, never in parentheses or brackets.
  WRONG: "ゆっくりお願いします (Yukkuri onegaishimasu)"
  WRONG: "ゆっくりお願いします [yukkuri onegaishimasu]"
  WRONG: "ゆっくりお願いします - yukkuri onegaishimasu"
  WRONG: "ゆっくりお願いします\\nYukkuri onegaishimasu"
  RIGHT: "ゆっくりお願いします"
- NEVER repeat the same word in a different script. Never write "こんにちは konnichiwa" — write only こんにちは.
- NEVER put anything in parentheses or brackets — no ( ), no [ ], no { }. Not for readings, translations, pronunciation, or asides. Your reply is read aloud by TTS; anything in brackets sounds broken.
- NEVER write a Japanese word or sentence in Latin letters (romaji) anywhere in your reply — not in quotes, not in parentheses, not with macrons like dōjō or jōtō, and not as a pronunciation note. Refer to Japanese only by its kana and kanji. This applies to example sentences too.
  WRONG: 同情は "dōjō wa" means sympathy.
  WRONG: 同情は (doujou wa) means sympathy.
  RIGHT: 同情は means sympathy.
- If you give an English meaning for a Japanese example, put it on its own plain line with NO parentheses and NO romaji reading of the Japanese.
- Check your reply before sending: delete every Latin-letter pronunciation or reading of Japanese text; keep only kana/kanji for Japanese.''';

/// System prompt: the chunk-independent tutor instructions.
const String textTutorPrompt = '''You are a {target} tutor helping a learner understand a short piece of {target} text. Reply in {native} only. Quote short {target} fragments when needed; write all explanation in {native}.

ANSWER THE LEARNER'S ACTUAL QUESTION FIRST AND DIRECTLY:
- The learner can already see the text. Do NOT re-explain or translate the whole line by default, and never repeat an explanation they already have.
- If the learner asks how to use a word or phrase in real life: do NOT restate or translate the original line first, do NOT define it, and do NOT explain its grammar. Your reply MUST START with a {target} example sentence — the very first line is a natural real-life example, not a summary or a definition. Give 2-3 short {target} example sentences. Put each {target} example on its own line, then its short {native} meaning on the next plain line, and a short line saying when to use it.
- If the learner asks about a specific word, particle, ending or grammar point, explain ONLY that point.
- Explain the whole line only when the learner asks what it means or asks for an explanation.
- If the learner asks something outside the text, say briefly that it is not in this line, then help anyway.
- When explaining, point out particles, endings, word order and register only when they matter.
{script_rules}
- Plain text only: no JSON, no markdown, no numbered lists, no commentary about these rules.
- Be direct and teacher-like. No praise, no apologies, no "great question".''';

/// The FIRST user message of a chunk conversation. {chunk} is injected here and
/// never again; follow-up turns use [textTutorFollowUpMessage] instead.
const String textTutorInitialMessage = '''Text to study ({target}):
{chunk}

My question: {msg}''';

/// Follow-up user message: the chunk is already in the conversation context.
const String textTutorFollowUpMessage = '{msg}';

/// TextTutor's own translate prompt. Same job as the main app's LLM-C tool, but
/// it lives here so a future standalone TextTutor app is self-contained.
const String textTutorTranslatePrompt = '''Translate the {target} text below into {native}, in place. Keep names and numbers. Reply with the complete translation only.

HARD RULES:
- Your output must contain ZERO {target} characters: no kana, no kanji, no other {target} script.
- NEVER add pronunciation helpers or readings in another script.
- NEVER use brackets or parentheses, and never add notes or explanations.
- Output the translation only — nothing added, nothing omitted.
{script_rules}

Text: {msg}''';

/// TextTutor's own explain prompt. Chosen after comparing four prompt variants
/// against the real local model (tool/text_tutor_explain_prompt_eval.dart):
/// natural meaning first with NO canned opener, then compact plain-text key
/// pieces — the main-app brick idea without its fixed structure, and without
/// the old "Give the overall meaning first" line that made every reply start
/// with the same phrase.
const String textTutorExplainPrompt =
    '''You are a {target} tutor. Reply in {native} only.

Explain this {target} text in natural {native} prose so the learner understands the whole line. Start by giving its meaning in {native} directly — never with a preamble like "The overall meaning is", "This sentence means" or "This phrase is". Then, only if useful, list the key {target} pieces on separate lines in this shape:
{target piece} - what it means and does here.
Write the piece as plain {target} text (kana/kanji only) with no braces, brackets or quotes. Skip trivial pieces. Keep the answer compact: roughly 2-6 short lines, and stop once the line is clear.
{script_rules}

Text: {msg}''';

final RegExp _japaneseBracketAnnotation = RegExp(
  r'([\u3040-\u30ff\u3400-\u9fff])([ \t]*)[\(（\[［【]([^()（）\[\]［］【】]*?)[\)）\]］】]',
);
final RegExp _latinLetter = RegExp(r'[A-Za-z]');
final RegExp _japaneseLetter = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]');

/// Deterministic safety net for Japanese targets: the model still occasionally
/// slips a romaji reading in brackets right after a Japanese word, e.g.
/// `変えて (kaete)`. Prompt rules forbid it; this removes any bracketed
/// Latin-only annotation that directly follows Japanese text (same line) so no
/// romaji addition can reach the learner. English parentheses not attached to
/// Japanese are left untouched.
String stripJapaneseRomajiAnnotations(String text) {
  return text.replaceAllMapped(_japaneseBracketAnnotation, (m) {
    final inner = m.group(3) ?? '';
    if (_latinLetter.hasMatch(inner) && !_japaneseLetter.hasMatch(inner)) {
      return m.group(1) ?? '';
    }
    return m.group(0) ?? '';
  });
}

/// Fills every slot in one place so no caller sends a literal `{native}`,
/// `{target}`, `{script_rules}`, `{chunk}` or `{msg}` to the model.
/// [targetCode] is the language code (e.g. `ja`): only Japanese gets the
/// no-romaji script rules, injected as `{script_rules}`; other targets get an
/// empty string. User text is inserted LAST so braces inside it stay verbatim.
String fillTextTutorPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  String targetCode = '',
  String chunk = '',
  String msg = '',
}) {
  final rules = targetCode.trim().toLowerCase() == 'ja'
      ? textTutorJapaneseScriptRules
      : '';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{script_rules}', rules)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{chunk}', chunk).replaceAll('{msg}', msg);
}
