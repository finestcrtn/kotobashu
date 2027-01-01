// LLM tool: "How to say that".
//
// The learner knows WHAT they want to say (in their native language) but not
// HOW to say it in the language they are learning. Two INDEPENDENT hidden
// calls, made one after the other:
//   1. translate the native phrase into the target language;
//   2. explain that translation, in the native language, part by part.
//
// Neither call sees the conversation: each is the same two-turn shape as the
// other hidden tools (a system prompt plus one user turn), and neither touches
// TTS, the brain's context, or the mistake bank. Both prompts are universal
// (see prompts/how_to_say_prompt.dart), so this works for every pair, including
// ones the user creates later, without shipping a per-pair file.
//
// Cancellation is shared: the caller passes one CancelToken and a generation
// from ToolHarness to both calls, and checks isStale() between them.
import '../debug/debug_log.dart';
import '../stt/language_pair.dart';
import 'how_to_say_reply_parser.dart';
import 'llm_client.dart';
import '../prompts/prompt_system.dart';
import 'prompts/how_to_say_prompt.dart' show fillHowToSayPrompt;

/// First call: a native phrase → a natural target-language sentence.
///
/// Returns null when the phrase is empty, the call was cancelled, or the model
/// returned unusable text. [systemPrompt] is the universal translate prompt;
/// an empty value falls back to the shipped const.
Future<String?> translateHowToSayPhrase({
  required LlmClient client,
  required String phrase,
  required String systemPrompt,
  required String nativeLang,
  required String targetLang,
  double temperature = 0.1,
  CancelToken? cancelToken,
}) async {
  final input = phrase.trim();
  if (input.isEmpty) return null;

  final template = systemPrompt.trim().isEmpty
      ? PromptRegistry.howToSayTranslateBase
      : systemPrompt;
  final sys = fillHowToSayPrompt(
    template,
    nativeLanguage: LanguagePair.nameOf(nativeLang),
    targetLanguage: LanguagePair.nameOf(targetLang),
    phrase: input,
  );
  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': sys},
    {'role': 'user', 'content': input},
  ];
  DebugLog.log('HOWTO-SYS', 'chars=${sys.length}');
  DebugLog.log('HOWTO-REQ', 'chars=${input.length}\n$input');

  try {
    final raw = await client.chatCompletion(
      messages: messages,
      stream: false,
      temperature: temperature,
      cancelToken: cancelToken,
    );
    final out = cleanHowToSayTranslation(raw, original: input);
    DebugLog.log('HOWTO-OUT', out == null ? 'null' : '«$out»');
    return out;
  } on LlmCancelledException {
    DebugLog.log('HOWTO', 'translation cancelled');
    return null;
  } catch (e) {
    DebugLog.log('HOWTO', 'translation failed: $e');
    return null;
  }
}

/// Second call: explain the translation from the first call, in the native
/// language. Completely independent of call one — it receives the phrase and
/// the translation as text, never the conversation or the model's first turn.
Future<String?> explainHowToSayTranslation({
  required LlmClient client,
  required String phrase,
  required String translation,
  required String systemPrompt,
  required String nativeLang,
  required String targetLang,
  double temperature = 0.2,
  CancelToken? cancelToken,
}) async {
  final input = translation.trim();
  if (input.isEmpty) return null;

  final template = systemPrompt.trim().isEmpty
      ? PromptRegistry.howToSayExplainBase
      : systemPrompt;
  final sys = fillHowToSayPrompt(
    template,
    nativeLanguage: LanguagePair.nameOf(nativeLang),
    targetLanguage: LanguagePair.nameOf(targetLang),
    phrase: phrase.trim(),
    translation: input,
  );
  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': sys},
    {'role': 'user', 'content': input},
  ];
  DebugLog.log('HOWTO-EXPLAIN-SYS', 'chars=${sys.length}');

  try {
    final raw = await client.chatCompletion(
      messages: messages,
      stream: false,
      temperature: temperature,
      cancelToken: cancelToken,
    );
    final out = cleanHowToSayExplanation(raw, original: input);
    DebugLog.log('HOWTO-EXPLAIN-OUT', out == null ? 'null' : '«$out»');
    return out;
  } on LlmCancelledException {
    DebugLog.log('HOWTO', 'explanation cancelled');
    return null;
  } catch (e) {
    DebugLog.log('HOWTO', 'explanation failed: $e');
    return null;
  }
}
