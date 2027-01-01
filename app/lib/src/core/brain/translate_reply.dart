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
// App-side skip gate (hasAnyTarget): when the message contains no TARGET-language
// characters we do NOT make an LLM call at all — there is nothing to
// translate. The chip is only shown on bubbles that pass this gate.
import 'llm_client.dart';
import '../debug/debug_log.dart';
import '../lang/pack_checks.dart';
import '../stt/language_pair.dart';
import '../stt/script_check.dart';
import '../prompts/prompt_system.dart';

/// App-side skip gate: does [text] contain characters of the TARGET language?
/// Determined by the app, NOT by the LLM. The translate tool is fully skipped —
/// no LLM call at all — when this returns false ("nothing to translate"). Also
/// used by the UI to show the translate chip only on bubbles worth translating.
///
/// This was `hasAnyJapanese`, a hardcoded kana/kanji test, in eight places. That
/// is the check that decides whether a second language can work at all: with it
/// unchanged, a Russian pack offers a translate chip on every bubble and then
/// makes a call that can never succeed. It is now [target]-driven.
bool hasAnyTarget(String text, String target) =>
    PackChecks.forTarget(target, 'en').hasAnyTarget(text);

/// The same gate, but with the pack's OWN rules from `checks.json`.
///
/// [hasAnyTarget] derives the shipped rules from the target code, which is right
/// for a call site with nothing but a language code. A pack can also carry its
/// own list, so the app passes this one and the harness passes the other.
bool hasAnyTargetWith(String text, PackChecks checks) =>
    checks.hasAnyTarget(text);

/// Hidden translate call (LLM-C). Receives [message] (the assistant's raw
/// bubble text), renders the COMPLETE original message fully in English
/// (every Japanese portion translated in place, English portions untouched),
/// and returns the all-English version. Null when skipped (no Japanese) or
/// the call failed / returned unusable text.
///
/// [systemPrompt] is the live text of references/translate.md (seeded from
/// the `translatePrompt` const on first run, edit-live after — same pattern
/// as the other tools).
///
/// Does NOT touch the brain, session context, or TTS. Applies to all modes.
Future<String?> translateToEnglish({
  required LlmClient client,
  required String message,
  required String systemPrompt,
  required String targetLang,
  required String nativeLang,
  double temperature = 0.1,
  CancelToken? cancelToken,
}) async {
  // App-side skip: no target-language text → no LLM call at all.
  if (message.trim().isEmpty || !hasAnyTarget(message, targetLang)) return null;

  final sys = systemPrompt.trim().isEmpty ? PromptRegistry.translateBase : systemPrompt;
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
    var out = _clean(
      raw,
      original: message,
      targetLang: targetLang,
      nativeLang: nativeLang,
    );
    // Small/on-device models occasionally leave a single word or phrase in the
    // target language (e.g. "On the バド, your grades..."). Try once more with
    // the model's own answer as feedback; if that still isn't perfect, show the
    // best non-empty translation anyway. An empty bubble is never better.
    final cancelled = cancelToken?.isCancelled ?? false;
    if (out == null && raw.trim().isNotEmpty && !cancelled) {
      final targetName = LanguagePair.nameOf(targetLang);
      final nativeName = LanguagePair.nameOf(nativeLang);
      final retryMessages = <Map<String, dynamic>>[
        {'role': 'system', 'content': filled},
        {'role': 'user', 'content': message},
        {'role': 'assistant', 'content': raw},
        {
          'role': 'user',
          'content':
              'Your previous answer still contains $targetName or pronunciation '
              'helpers. Translate EVERY $targetName part into $nativeName. '
              'The answer must contain ZERO $targetName characters, no readings '
              'and no notes. Reply with only the complete $nativeName translation.',
        },
      ];
      DebugLog.log('TRANSLATE-RETRY', 'previous answer needs a second pass');
      final retryRaw = await client.chatCompletion(
        messages: retryMessages,
        stream: false,
        temperature: temperature,
        cancelToken: cancelToken,
      );
      DebugLog.log(
        'TRANSLATE-RETRY-RAW',
        'chars=${retryRaw.length}\n$retryRaw',
      );
      final retryClean = _clean(
        retryRaw,
        original: message,
        targetLang: targetLang,
        nativeLang: nativeLang,
      );
      final retryLoose = _looseClean(
        retryRaw,
        original: message,
        nativeLang: nativeLang,
      );
      final firstLoose = _looseClean(
        raw,
        original: message,
        nativeLang: nativeLang,
      );
      out = retryClean ?? retryLoose ?? firstLoose;
    } else if (out == null) {
      out = _looseClean(raw, original: message, nativeLang: nativeLang);
    }
    DebugLog.log(
      'TRANSLATE-OUT',
      out == null ? 'null (keep original)' : '«$out»',
    );
    return out;
  } on LlmCancelledException {
    DebugLog.log('TRANSLATE', 'cancelled');
    return null;
  } catch (e) {
    DebugLog.log('TRANSLATE', 'call failed: $e');
    return null;
  }
}

/// Output-validation guard: a "clean" translation must be in the user's own
/// language and free of annotation artifacts. Rejects (returns null) any LLM
/// output that still leaks the source language or "(arigatou gozaimasu)"-style
/// transliterations, so garbage never reaches the visible bubble — the app
/// simply keeps the original text instead.
bool _isDirty(String t, String targetLang, String nativeLang) {
  // Leftover target-script text → the source language was not translated.
  //
  // This is the mirror of the skip gate: the call is made because the message
  // HAS target text, so a result that still has mostly some was not translated.
  final targetFamily = LanguagePair.scriptFamily[targetLang];
  if (targetFamily != 'latin') {
    // A CJK / Cyrillic / Hangul target shares its script with almost nothing
    // that survives translation intact, so ANY target-script letter means the
    // model echoed or half-translated. Strict is right, and it is what the
    // Japanese pack has always relied on.
    if (hasAnyTarget(t, targetLang)) return true;
  } else {
    // A LATIN-script target cannot use the same rule. Latin letters are also
    // every brand name, product name and loanword, so "contains one Latin
    // letter" does not mean "untranslated": «Я работаю в Google» is a complete,
    // correct translation that the strict rule threw away — and because the
    // caller keeps the original on a null result, that looked exactly like the
    // button doing nothing.
    //
    // The real question is whether the output is still MOSTLY the source, so
    // that is what is measured.
    final p = ScriptCheck.profileOf(t);
    final source = p.latin;
    final native = _lettersIn(p, LanguagePair.scriptFamily[nativeLang]);
    if (source == 0) return false; // nothing left in the source script
    if (native == 0) return true; // nothing at all in the user's language
    if (source > native) return true; // still mostly the source language
  }
  // NOTE: parenthetical Latin text is NOT itself rejected. Subtitle lines
  // legitimately translate to "(laughs) ..." or "(Taiki) ..."; rejecting every
  // "(word)" silently discarded valid translations. Romaji annotation
  // artifacts are still caught by the standalone-token check below, and
  // leftover target script is already rejected above.
  // Known romaji transliterations as standalone words (arigatou, gozaimasu…).
  // Japanese artifacts, so only checked for a Japanese target: for a Russian
  // learner these words are not what a mistranslation looks like, and checking
  // them anyway would only ever produce false rejections.
  if (targetLang == 'ja') {
    const tokens = <String>[
      'arigatou',
      'gozaimasu',
      'konnichiwa',
      'konbanwa',
      'onegaishimasu',
      'sayounara',
      'sayonara',
      'majide',
      'mazide',
      'yabai',
      'sugoi',
      'kawaii',
      'daijoubu',
      'genki',
      'sumimasen',
      'gomen',
      'oishii',
      'tanoshii',
      'omoshiroi',
      'yoroshiku',
      'doumo',
      'hontouni',
      'daijobu',
      'tabemashou',
    ];
    final lower = t.toLowerCase();
    for (final tk in tokens) {
      final re2 = RegExp('(^|[^a-z])$tk([^a-z]|\$)');
      if (re2.hasMatch(lower)) return true;
    }
  }
  return false;
}

/// How many letters of [text] belong to [family] per [ScriptCheck.profileOf].
int _lettersIn(ScriptProfile p, String? family) => switch (family) {
  'cjk' => p.kana + p.kanji,
  'cyrillic' => p.cyrillic,
  'hangul' => p.hangul,
  'latin' => p.latin,
  _ => p.other,
};

/// Light cleanup of a raw translate output: strip whitespace and any stray
/// enclosing quote pair, then validate. Returns null when the output is
/// unusable (empty, echoes the original, or is dirty — leftover Japanese or
/// romaji artifacts).
String? _clean(
  String raw, {
  required String original,
  required String targetLang,
  required String nativeLang,
}) {
  final t = _looseClean(raw, original: original, nativeLang: nativeLang);
  if (t == null) return null;
  if (_isDirty(t, targetLang, nativeLang)) {
    DebugLog.log(
      'TRANSLATE-CLEAN',
      'imperfect output (leftover target/romaji): «$t»',
    );
    return null;
  }
  return t;
}

/// Final fallback gate: accept ANY non-empty answer that is not just the
/// original, as long as it contains at least some native-language text. Used
/// when both the strict pass and the corrective retry still contain a leftover
/// source word — something readable beats an empty bubble.
String? _looseClean(
  String raw, {
  required String original,
  required String nativeLang,
}) {
  var t = raw.trim();
  if (t.isEmpty) return null;
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')))) {
    t = t.substring(1, t.length - 1).trim();
  }
  if (t.isEmpty || t == original) return null;
  final family = LanguagePair.scriptFamily[nativeLang];
  if (family != null) {
    final profile = ScriptCheck.profileOf(t);
    if (_lettersIn(profile, family) == 0) return null;
  }
  return t;
}
