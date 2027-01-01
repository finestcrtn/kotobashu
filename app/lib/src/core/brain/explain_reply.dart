// LLM tool: "explain" — a contextless, per-word breakdown of the current
// assistant (LLM-A) message, shown in its own minimizable bubble.
//
// Same hidden-call family as LLM-C translate: the model receives ONLY the
// assistant bubble's text (filled into the per-pack prompt + one user turn),
// never the session history, never TTS, and never the brain's system prompt.
// It does NOT translate the message — that is a separate tool. It explains the
// TARGET-language words, in the user's NATIVE language, and skips native text.
//
// Purely visual: the result lives in page-level state keyed by message id, so
// it can never enter the model context or the mistake bank.
import 'llm_client.dart';
import '../debug/debug_log.dart';
import 'correction_gate.dart' show hasTargetLanguageText;
import '../prompts/prompt_system.dart';

/// Hard ceiling on the visible breakdown, even if a model ignores the prompt's
/// own "under 600 characters" rule. A runaway explanation must not push the
/// reply card off the screen.
const int kMaxExplanationChars = 700;

/// Hidden explain call. Returns null when skipped (no target-language text),
/// cancelled, failed, or unusable — the UI then simply shows no bubble.
Future<String?> explainMessage({
  required LlmClient client,
  required String message,
  required String systemPrompt,
  required String targetLang,
  required String nativeLang,
  double temperature = 0.2,
  int? maxChars = kMaxExplanationChars,
  int? maxTokens,
  CancelToken? cancelToken,
}) async {
  // Same-script pairs need the function-word gate: "has a Latin letter" is not
  // enough to tell German from English. Different-script pairs still use the
  // script profile. Native-only messages are never explained.
  if (!hasTargetLanguageText(
    text: message,
    target: targetLang,
    native: nativeLang,
  )) {
    return null;
  }

  final sys = systemPrompt.trim().isEmpty ? PromptRegistry.explainBase : systemPrompt;
  final filled = sys.replaceAll('{msg}', message);
  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': filled},
    {'role': 'user', 'content': message},
  ];
  DebugLog.log('EXPLAIN-SYS', 'chars=${sys.length}');
  DebugLog.log('EXPLAIN-REQ', 'chars=${message.length}\n$message');

  try {
    final raw = await client.chatCompletion(
      messages: messages,
      stream: false,
      temperature: temperature,
      maxTokens: maxTokens,
      cancelToken: cancelToken,
    );
    final out = cleanExplanation(raw, original: message, maxChars: maxChars);
    DebugLog.log('EXPLAIN-OUT', out == null ? 'null (no bubble)' : '«$out»');
    return out;
  } on LlmCancelledException {
    DebugLog.log('EXPLAIN', 'cancelled');
    return null;
  } catch (e) {
    DebugLog.log('EXPLAIN', 'call failed: $e');
    return null;
  }
}

/// Trims fences/quotes, rejects empty or echoed output, and caps the length at
/// a line boundary so the bubble stays compact. Returns null for junk.
String? cleanExplanation(
  String raw, {
  required String original,
  int? maxChars = kMaxExplanationChars,
}) {
  var t = raw.trim();
  if (t.startsWith('```')) {
    final firstBreak = t.indexOf('\n');
    if (firstBreak > 0) t = t.substring(firstBreak + 1);
    final fence = t.lastIndexOf('```');
    if (fence >= 0) t = t.substring(0, fence);
    t = t.trim();
  }
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')))) {
    t = t.substring(1, t.length - 1).trim();
  }
  // The prompt's explicit "nothing to explain" answer. The app-side gate
  // normally prevents the call for native-only text; this is the belt-and-
  // braces guard for a mixed reply whose target part the model found empty.
  if (t.isEmpty ||
      t == original.trim() ||
      t.toLowerCase() == '(none)' ||
      t.toLowerCase() == '(нет)' ||
      t.toLowerCase() == '(keine)') {
    return null;
  }
  t = _cleanExplanationLines(t);
  // `maxChars == null` means "never truncate" (TextTutor shows the full
  // explanation in a scrollable bubble). The main app keeps its 700 cap.
  if (maxChars == null || t.length <= maxChars) return t;
  final cut = t.lastIndexOf('\n', maxChars);
  final end = cut > maxChars ~/ 2 ? cut : maxChars;
  return '${t.substring(0, end).trimRight()}…';
}

final RegExp _japaneseChars = RegExp(r'[\u3040-\u30ff\u3400-\u9fff々ー]');
final RegExp _kanaOrLatinReading = RegExp(
  r'[\(（\[［【][^()（）\[\]［］【】]*[a-zA-Z\u3040-\u30ff][^()（）\[\]［］【】]*[\)）\]］】]',
);

/// Small deterministic cleanup for the explain bubble: a Japanese chunk never
/// contains spaces between its word and particle (`今日 は` -> `今日は`), and a
/// parenthesised reading next to a Japanese chunk is furigana/romaji noise.
String _cleanExplanationLines(String text) {
  final out = <String>[];
  for (final rawLine in text.split('\n')) {
    final sep = rawLine.indexOf(' - ');
    if (sep <= 0 || !_japaneseChars.hasMatch(rawLine.substring(0, sep))) {
      out.add(rawLine);
      continue;
    }
    var chunk = rawLine.substring(0, sep).trim();
    final rest = rawLine.substring(sep + 3);
    chunk = chunk.replaceAll(_kanaOrLatinReading, '');
    chunk = chunk.replaceAll(RegExp(r'[ \t　]+'), '');
    out.add('$chunk - $rest');
  }
  return out.join('\n');
}
