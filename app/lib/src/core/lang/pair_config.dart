import '../stt/language_pair.dart';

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
