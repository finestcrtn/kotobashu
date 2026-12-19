// Universal prompts for the TextTutor mini app.
//
// Like how_to_say_prompt.dart and unlike master/suggest/translate/explain in
// prompts.dart, these do NOT live in a language pack and are never seeded into
// references/<pack>/*.md. TextTutor is pair-gated to English -> Japanese for now,
// but the prompts carry language slots so the day another pair is enabled no new
// prompt has to be written.
//
// The tutor prompt is the "master" prompt for a chunk conversation. The chunk
// itself is placed ONLY in the first user message, through {chunk}; follow-up
// questions send only {msg}. The model already has the first message in context,
// so the chunk never has to be repeated.
library;

/// System prompt: the chunk-independent tutor instructions.
const String textTutorPrompt = '''You are a patient {target} tutor helping a learner understand a short piece of {target} text. Reply in {native} only. Quote short {target} fragments when they are needed, but explain everything in {native}.

Keep answers compact and specific to the text in front of you:
- Explain the meaning of the line, then the words and grammar that make it work.
- Point out particles, endings, word order and register when they matter.
- Use short {target} fragments in quotes; never add romaji, furigana or pronunciation helpers.
- Do not translate the whole line unless the learner asks for that.
- Plain text only: no JSON, no markdown, no numbered lists, no commentary about these rules.
- If the learner asks about something outside the text, say briefly that it is not in this line, then help anyway.
- Be direct and teacher-like. No praise, no apologies, no "great question".''';

/// The FIRST user message of a chunk conversation. {chunk} is injected here and
/// never again; follow-up turns use [textTutorFollowUpMessage] instead.
const String textTutorInitialMessage = '''Text to study ({target}):
{chunk}

My question: {msg}''';

/// Follow-up user message: the chunk is already in the conversation context.
const String textTutorFollowUpMessage = '{msg}';

/// TextTutor's own translate prompt. Same job as the main app's LLM-C tool, but it
/// lives here so a future standalone TextTutor app is self-contained.
const String textTutorTranslatePrompt = '''Translate the {target} text below into {native}, in place. Keep names and numbers. Reply with the complete translation only.

HARD RULES:
- Your output must contain ZERO {target} characters: no kana, no kanji, no other {target} script.
- NEVER add romaji, furigana or Latin-letter pronunciation.
- NEVER use brackets or parentheses, and never add notes or explanations.
- Output the translation only — nothing added, nothing omitted.

Text: {msg}''';

/// TextTutor's own explain prompt: a teacher-style walkthrough of the chunk, not
/// the per-word brick list of the main app's explain tool.
const String textTutorExplainPrompt = '''You are a {target} teacher explaining one line of text to a learner who speaks {native}. Reply in {native} only.

Explain how this line works, the way a good teacher would at the board:
- Give the overall meaning first.
- Then walk through the important words and grammar: what each one contributes and why this form is used here.
- Quote short {target} fragments; never add romaji or furigana.
- Stay under 700 characters. Plain text only, no markdown, no JSON, no notes about these rules.

Text: {msg}''';

/// Fills every slot in one place so no caller sends a literal `{native}`,
/// `{target}`, `{chunk}` or `{msg}` to the model. User text is inserted LAST so
/// braces inside the text are never treated as another slot.
String fillTextTutorPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  String chunk = '',
  String msg = '',
}) => template
    .replaceAll('{native}', nativeLanguage)
    .replaceAll('{target}', targetLanguage)
    .replaceAll('{chunk}', chunk)
    .replaceAll('{msg}', msg);
