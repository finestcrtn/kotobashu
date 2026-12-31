import '../debug/debug_log.dart';
import '../stt/language_pair.dart';
import 'language_pack.dart';
import 'pair_registry.dart';

/// The language pair stored in `config.json` under `targetLang`/`nativeLang`.
///
/// Both keys are optional and independent: a config written before the setting
/// exists has neither, which reads as the shipped pair rather than as an error.
/// That matters because an existing install must keep working, and a missing key
/// is the normal state of every config that predates this setting.
///
/// Codes are validated against [LanguagePair.languageNames] rather than trusted,
/// so a hand-edited or truncated config cannot put a code in that STT's script
/// check does not know — which would make **every** utterance fail validation and
/// return an empty transcript, a failure with no error message anywhere.
LanguagePair configuredPair(Map<String, dynamic>? cfg) {
  final rawTarget = cfg?['targetLang'];
  final rawNative = cfg?['nativeLang'];
  return LanguagePair(
    target: _knownCode(rawTarget) ?? LanguagePair.engJpFallbackTarget,
    native_: _knownCode(rawNative) ?? LanguagePair.engJpFallbackNative,
  );
}

/// A language code we actually have a name for, or null.
String? _knownCode(Object? raw) {
  if (raw is! String) return null;
  final code = raw.trim().toLowerCase();
  if (code.isEmpty) return null;
  if (!LanguagePair.languageNames.containsKey(code)) return null;
  if (!LanguagePair.supportedLanguages.contains(code)) return null;
  return code;
}

/// The two config keys, named once so the writer and the reader cannot drift.
const String kConfigTargetLang = 'targetLang';
const String kConfigNativeLang = 'nativeLang';

/// The config key holding the SELECTED PACK's id, as distinct from the pair.
///
/// Added after booting the real app showed the two being conflated: the pair is
/// written as `ja-en` (`target-native`, which is what `LanguagePair.id` builds)
/// while the pack is `eng-jp` ("English -> Japanese", the way a person says it).
/// Feeding the pair id to the pack resolver produced an empty
/// `references/ja-en/` and a silent fallback for every prompt.
///
/// The pair keys stay: STT's script check needs the two codes and has no
/// business knowing what a pack is. This key is what the PACK resolver reads.
const String kConfigPackId = 'packId';

/// When true the Translate button uses Google on the whole reply instead of a
/// hidden LLM call. On by default; absent on older installs means enabled.
const String kConfigOnlineTranslations = 'onlineTranslations';

/// Which backend resolves tap-to-translate for pairs with no dictionary:
/// `google` (default, fast, cached) or `llm` (slower, context-aware, offline).
/// Only meaningful for API-backed packs; dictionary packs ignore it.
const String kConfigWordLookupSource = 'wordLookupSource';
const String kWordLookupSourceGoogle = 'google';
const String kWordLookupSourceLlm = 'llm';

/// When true replies are spoken by Microsoft Edge's online neural voices
/// instead of the bundled Supertonic model. Off by default: an absent key on
/// an existing install must keep it fully offline.
const String kConfigOnlineTts = 'onlineTts';

/// Optional online-voice settings, written by the TTS settings page. Both are
/// starting values for new installs; a missing or hand-edited value falls back
/// to the shipped persona / speed rather than breaking speech.
const String kConfigOnlineTtsVoice = 'onlineTtsVoice';
const String kConfigOnlineTtsSpeed = 'onlineTtsSpeed';

/// When true, the hidden proofreader runs automatically after every reply.
/// Off by default: an absent key keeps the old install behaviour of a manual
/// "Check grammar" button next to the last user bubble instead of an extra
/// LLM call per turn.
const String kConfigAutoGrammarCheck = 'autoGrammarCheck';

/// When true (the default), the "How to say that" tool explains its
/// translation automatically right after translating it. When false, the
/// popup shows an "Explain translation" button instead. An absent key keeps
/// the automatic behaviour for existing installs.
const String kConfigHowToSayAutoExplain = 'howToSayAutoExplain';

/// TextTutor mini-app settings, persisted in the same config.json but with
/// their own keys so they never change main-app behavior.
/// `speakAnswers` defaults to ON (absent = true). Auto translate and auto
/// explain default to OFF (absent = false) so opening a chunk does not make
/// surprise LLM/network calls until the learner turns them on.
const String kConfigTextTutorSpeakAnswers = 'textTutorSpeakAnswers';
const String kConfigTextTutorAutoTranslate = 'textTutorAutoTranslate';
const String kConfigTextTutorAutoExplain = 'textTutorAutoExplain';

/// Remembered chunk-size preset for the NEXT new TextTutor session
/// (`small` / `normal` / `big` / `huge`). Existing sessions keep their own
/// stored preset.
const String kConfigTextTutorChunkSize = 'textTutorChunkSize';

/// TextTutor's two independent font-size sliders: main chunk text and tool
/// text (translations, explanations, tutor chat). Stored as doubles in
/// config.json; absent keys keep the original sizes for existing installs.
const String kConfigTextTutorMainFontSize = 'textTutorMainFontSize';
const String kConfigTextTutorToolFontSize = 'textTutorToolFontSize';
const double kTextTutorMainFontSizeDefault = 20;
const double kTextTutorToolFontSizeDefault = 14;
const double kTextTutorMainFontSizeMin = 14;
const double kTextTutorMainFontSizeMax = 32;
const double kTextTutorToolFontSizeMin = 11;
const double kTextTutorToolFontSizeMax = 24;

/// Reads the setting defensively: an unknown or hand-edited value means the
/// original Google backend, never a half-configured LLM resolver.
String wordLookupSourceFromConfig(Object? raw) => raw == kWordLookupSourceLlm
    ? kWordLookupSourceLlm
    : kWordLookupSourceGoogle;

/// Reconciles the stored pack id against the stored pair, returning the id the
/// app should actually load.
///
/// Returns [configuredId] unchanged when the two agree, when there is no id (a
/// config written before the key existed), or when the id names a pack that is
/// simply absent — an absent custom pack must not be replaced by a shipped one
/// on a technicality.
///
/// **They disagree** when the config was written by the pair-switch bug that
/// saved the new pair under the previous pack's id. The PAIR wins: it is the
/// user's actual selection, and STT has already been handed it. Trusting the
/// stale id would silently undo the switch, which is the bug's original symptom
/// wearing a different hat.
///
/// Null in return means "no shipped pack serves this pair" — the caller keeps the
/// pair for STT and loads no pack, which is honest: a Russian learner asking for a
/// French pack gets no Japanese.
String? resolveConfigPackId({
  required String? configuredId,
  required LanguagePair pair,
}) {
  if (configuredId == null || configuredId.isEmpty) return configuredId;
  final pack = PairRegistry.resolve(configuredId);
  if (pack.target == pair.target && pack.native == pair.native_) {
    return configuredId;
  }
  final wanted = LanguagePack.shippedFor(pair.target, pair.native_);
  DebugLog.log(
    'LANG',
    'INCONSISTENT config: packId=$configuredId is '
        '${pack.target}-${pack.native} but the pair says '
        '${pair.target}-${pair.native_} — loading '
        '${wanted?.id ?? "no shipped pack for that pair"} instead',
  );
  return wanted?.id;
}
