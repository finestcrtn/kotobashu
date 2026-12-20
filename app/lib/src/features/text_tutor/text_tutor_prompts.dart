// Universal prompts for the TextTutor mini app.
//
// Short, explicit prompts tuned on Gemma 4 E2B (the small model that runs on
// Android). Earlier long prompt stacks with heavy instructions/examples leaked
// literal labels and made the model answer in Japanese; these follow the main
// app's proven style: one clear role, plain output rules, one short example for
// explain, and a strict native-language rule for the tutor chat.
//
// All prompts use {native}/{target} language-name slots so every pair works
// without per-pair files. Japanese-only extras (no-romaji script rules and the
// explain example) are injected through {script_rules} / {example} only when
// targetCode == 'ja'.
library;

/// Concise Japanese-only rules (kana/kanji only, no romaji/readings). Injected
/// via {script_rules} only for a Japanese target.
const String textTutorJapaneseScriptRules =
    'No romaji. No readings in ( ) or [ ].';

/// One concrete example for the explain output shape. Only Japanese gets it;
/// other languages work from the rules alone.
const String textTutorJapaneseExplainExample = '''
Example:
IN: 今日はいい天気ですね。
OUT:
今日は - today; topic marked by は
いい天気 - good weather; いい modifies 天気
ですね - isn't it; polite です + ね seeking agreement''';

/// System prompt for the per-chunk tutor chat. Tuned on E2B: short explicit
/// native-language-only rules, no long instruction stacks.
const String textTutorPrompt = '''You are a {target} tutor. You MUST write your answer in {native}. Never write explanation sentences in {target}. Use {target} ONLY for example sentences and quoted words.
Start your answer with an {native} explanation. Answer the learner's question directly and briefly. If they ask for examples, give 2-3 short natural {target} sentences: put each example on its own line, then its {native} meaning on the next line.
{script_rules}
No braces or brackets. Do not copy these rules.''';

/// The FIRST user message of a chunk conversation. {chunk} is injected here and
/// never again; follow-up turns use [textTutorFollowUpMessage] instead.
/// The final native-language reminder is deliberate: it keeps the small model
/// from drifting into target-only replies.
const String textTutorInitialMessage = '''Text to study ({target}):
{chunk}

My question: {msg}

Answer in {native}.''';

/// Follow-up user message: the chunk is already in the conversation context.
const String textTutorFollowUpMessage = '{msg}';

/// TextTutor's own translate prompt.
const String textTutorTranslatePrompt = '''Translate the {target} text below into {native}, in place. Keep names and numbers. Reply with the complete translation only.

HARD RULES:
- Your output must contain ZERO {target} characters: no kana, no kanji, no other {target} script.
- NEVER add pronunciation helpers or readings in another script.
- NEVER use braces or brackets, and never add notes or explanations.
- Output the translation only — nothing added, nothing omitted.
{script_rules}

Text: {msg}''';

/// TextTutor's own explain prompt: concise main-app-style building blocks with
/// a single worked example, chosen after E2B evaluation across three chunks.
const String textTutorExplainPrompt = '''You are a concise {target} tutor. Explain the {target} text to an {native} speaker by breaking it into meaningful building blocks. Reply in {native} only.

{example}

Rules:
- One line per block: {target} word or phrase - meaning; its grammar role here.
- Cover the important blocks in order. Group words that belong together.
- Explain particles, endings and forms simply.
- No intro, no summary, no closing line. Never write labels like PIECE.
- Write {target} only in its normal script; never add pronunciation helpers.
{script_rules}
- Never use braces or brackets around words.
Text: {msg}''';

final RegExp _japaneseBracketAnnotation = RegExp(
  r'([\u3040-\u30ff\u3400-\u9fff])([ \t]*)[\(（\[［【]([^()（）\[\]［］【】]*?)[\)）\]］】]',
);
final RegExp _latinLetter = RegExp(r'[A-Za-z]');
final RegExp _japaneseLetter = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]');

/// Deterministic safety net for Japanese targets: removes a bracketed
/// Latin-only annotation directly after Japanese text (e.g. `変えて (kaete)`).
String stripJapaneseRomajiAnnotations(String text) {
  return text.replaceAllMapped(_japaneseBracketAnnotation, (m) {
    final inner = m.group(3) ?? '';
    if (_latinLetter.hasMatch(inner) && !_japaneseLetter.hasMatch(inner)) {
      return m.group(1) ?? '';
    }
    return m.group(0) ?? '';
  });
}

/// Final user-facing cleanup for TextTutor model text: strips bracketed romaji
/// for Japanese and removes curly braces ({ } / fullwidth) everywhere.
String cleanTextTutorOutput(String text, {required bool japanese}) {
  final cleaned = japanese ? stripJapaneseRomajiAnnotations(text) : text;
  return cleaned.replaceAll(RegExp(r'[{}｛｝]'), '');
}

/// Fills every slot in one place so no caller sends a literal `{native}`,
/// `{target}`, `{script_rules}`, `{example}`, `{chunk}` or `{msg}` to the
/// model. [targetCode] gates the Japanese-only extras. User text is inserted
/// LAST so braces inside it stay verbatim.
String fillTextTutorPrompt(
  String template, {
  required String nativeLanguage,
  required String targetLanguage,
  String targetCode = '',
  String chunk = '',
  String msg = '',
}) {
  final isJapanese = targetCode.trim().toLowerCase() == 'ja';
  final rules = isJapanese ? textTutorJapaneseScriptRules : '';
  final example = isJapanese ? textTutorJapaneseExplainExample : '';
  final filled = template
      .replaceAll('{native}', nativeLanguage)
      .replaceAll('{target}', targetLanguage)
      .replaceAll('{script_rules}', rules)
      .replaceAll('{example}', example)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return filled.replaceAll('{chunk}', chunk).replaceAll('{msg}', msg);
}
