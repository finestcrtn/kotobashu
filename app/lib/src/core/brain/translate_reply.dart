// LLM-C translation tool — the VISUAL-ONLY "translate JP parts to English"
// flip on the LLM-A bubble (Phase 10, Task 3).
//
// Same hidden-call family as LLM-B (suggest_reply): a SEPARATE raw LLM call
// that receives ONLY the assistant's bubble message. It never enters the
// session/brain context, never influences the master reply, and — critically —
// NEVER touches TTS. The result is a display swap on the bubble: tap the
// translate chip → the mixed EN/JP text is replaced with the all-English
// version; tap again → back to the original. Pure visual state.
//
// App-side skip gate (hasAnyJapanese): when the message contains no Japanese
// characters we do NOT make an LLM call at all — there is nothing to
// translate. The chip is only shown on bubbles that pass this gate.
import 'llm_client.dart';
import '../debug/debug_log.dart';
import 'prompts/prompts.dart';
import '../stt/script_check.dart';

/// App-side skip gate: does [text] contain Japanese characters (kana or
/// kanji)? Determined by the app, NOT by the LLM. The translate tool is fully
/// skipped — no LLM call at all — when this returns false ("nothing to
/// translate"). Also used by the UI to show the translate chip only on
/// bubbles that actually contain Japanese.
bool hasAnyJapanese(String text) {
  final p = ScriptCheck.profileOf(text);
  return p.kana > 0 || p.kanji > 0;
}

/// Hidden translate call (LLM-C). Receives [message] (the assistant's raw
/// bubble text), renders the COMPLETE original message fully in English
/// (every Japanese portion translated in place, English portions untouched),
/// and returns the all-English version. Null when skipped (no Japanese) or
/// the call failed / returned unusable text.
///
/// [systemPrompt] is the live text of references/translate.md (seeded from
/// the `translatePrompt` const on first run, edit-live after — same pattern
/// as master.md/suggest.md).
///
/// Does NOT touch the brain, session context, or TTS. Applies to all modes.
Future<String?> translateToEnglish({
  required LlmClient client,
  required String message,
  required String systemPrompt,
  double temperature = 0.1,
  CancelToken? cancelToken,
}) async {
  // App-side skip: no Japanese → no LLM call at all (nothing to translate).
  if (message.trim().isEmpty || !hasAnyJapanese(message)) return null;

  final sys = systemPrompt.trim().isEmpty ? translatePrompt : systemPrompt;
  // Byte-exact QC shape: system = prompt with {msg} filled in place, plus the
  // raw message as the single user turn, streaming off (see tool/translate_qc).
  final filled = sys.replaceAll('{msg}', message);
  final messages = <Map<String, dynamic>>[
    {'role': 'system', 'content': filled},
    {'role': 'user', 'content': message},
  ];
  DebugLog.log('TRANSLATE-SYS', 'chars=${sys.length}');
  DebugLog.log('TRANSLATE-REQ', 'chars=${message.length}\n$message');

  try {
    // Translation is deterministic — keep it cold so it cannot drift. Passed
    // per call so the shared client.temperature is never mutated (used to race
    // the main reply's sampling).
    final raw = await client.chatCompletion(
      messages: messages,
      stream: false,
      temperature: temperature,
      cancelToken: cancelToken,
    );
    DebugLog.log('TRANSLATE-RAW', 'chars=${raw.length}\n$raw');
    final out = _clean(raw, original: message);
    DebugLog.log('TRANSLATE-OUT', out == null ? 'null (keep original)' : '«$out»');
    return out;
  } on LlmCancelledException {
    DebugLog.log('TRANSLATE', 'cancelled');
    return null;
  } catch (e) {
    DebugLog.log('TRANSLATE', 'call failed: $e');
    return null;
  }
}

/// Output-validation guard: a "clean" translation must contain NO Japanese
/// characters and NO romaji/annotation artifacts. Rejects (returns null) any
/// LLM output that still leaks kana/kanji or "(arigatou gozaimasu)"-style
/// transliterations, so garbage never reaches the visible bubble — the app
/// simply keeps the original mixed text instead.
bool _isDirty(String t) {
  // Leftover kana/kanji → untranslated Japanese remains.
  final p = ScriptCheck.profileOf(t);
  if (p.kana > 0 || p.kanji > 0) return true;
  // Latin text wrapped in parentheses/brackets → "word (reading)" annotations.
  final re = RegExp(r'[\(（\[［][A-Za-z]{2,}[\)）\]］]');
  if (re.hasMatch(t)) return true;
  // Known romaji transliterations as standalone words (arigatou, gozaimasu…).
  const tokens = <String>[
    'arigatou', 'gozaimasu', 'konnichiwa', 'konbanwa', 'onegaishimasu',
    'sayounara', 'sayonara', 'majide', 'mazide', 'yabai', 'sugoi', 'kawaii',
    'daijoubu', 'genki', 'sumimasen', 'gomen', 'oishii', 'tanoshii',
    'omoshiroi', 'yoroshiku', 'doumo', 'hontouni', 'daijobu', 'tabemashou',
  ];
  final lower = t.toLowerCase();
  for (final tk in tokens) {
    final re2 = RegExp('(^|[^a-z])$tk([^a-z]|\$)');
    if (re2.hasMatch(lower)) return true;
  }
  return false;
}

/// Light cleanup of a raw translate output: strip whitespace and any stray
/// enclosing quote pair, then validate. Returns null when the output is
/// unusable (empty, echoes the original, or is dirty — leftover Japanese or
/// romaji artifacts).
String? _clean(String raw, {required String original}) {
  var t = raw.trim();
  if (t.isEmpty) return null;
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')))) {
    t = t.substring(1, t.length - 1).trim();
  }
  if (t.isEmpty || t == original) return null;
  if (_isDirty(t)) {
    DebugLog.log('TRANSLATE-CLEAN',
        'rejected dirty output (leftover JP/romaji): «$t»');
    return null;
  }
  return t;
}