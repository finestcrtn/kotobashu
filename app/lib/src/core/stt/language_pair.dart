/// Represents the two languages the user works with: target (learning) and
/// native (already speaks). Used by script check, cascade, and brain prompt.
class LanguagePair {
  final String target;
  final String native_;
  const LanguagePair({required this.target, required this.native_});

  Set<String> get allowlist => {target, native_};

  /// The shipped pair, used when nothing is configured.
  ///
  /// Phase 21 Stage 4: this used to be the literal `'ja'`/`'en'` written into
  /// three separate places — here, `UserProfileFile.defaultTemplate`, and
  /// `SpeechService.init`. An existing `config.json` predates the pair setting
  /// entirely, so "absent" is the NORMAL state and must read as the shipped pair
  /// rather than as an error.
  static const engJpFallbackTarget = 'ja';
  static const engJpFallbackNative = 'en';

  /// Human-readable name for a code, or the code itself when unknown.
  static String nameOf(String code) => languageNames[code] ?? code;

  /// The pair, as `id`, for the config and the log.
  /// The pair's id, in the canonical order: `<native>-<target>`.
  ///
  /// Native FIRST — what the learner already speaks, then what they are learning.
  /// `eng-jp` is a speaker of English learning Japanese; `ru-en` is a speaker of
  /// Russian learning English. Getting this backwards is not cosmetic: the id IS
  /// the folder name, so an English speaker asking for Russian landed in the
  /// existing `ru-en` pack and was handed a Russian-native pair without being told.
  ///
  /// Use [idFor] rather than writing the interpolation out. The const pack
  /// constructors cannot call it, so `test/lang/pair_id_test.dart` asserts they
  /// agree.
  String get id => idFor(native: native_, target: target);

  /// Builds a pair id from its two languages, in the canonical order.
  static String idFor({required String native, required String target}) =>
      '$native-$target';

  /// Splits a canonical pair id back into its languages, native first.
  ///
  /// Returns null for anything that is not `<language>-<language>`, and for a
  /// pair of the same language twice — there is nothing to learn from yourself.
  static ({String native, String target})? parseId(String id) {
    final i = id.indexOf('-');
    if (i <= 0 || i == id.length - 1) return null;
    final a = id.substring(0, i).toLowerCase();
    final b = id.substring(i + 1).toLowerCase();
    if (a == b) return null;
    return (native: a, target: b);
  }

  @override
  String toString() => 'LanguagePair($target, $native_)';

  @override
  bool operator ==(Object other) =>
      other is LanguagePair &&
      other.target == target &&
      other.native_ == native_;

  @override
  int get hashCode => Object.hash(target, native_);

  /// Language code → human-readable name.
  ///
  /// These are the languages the whole pipeline can handle together: the TTS
  /// model (Supertonic 3) defines the narrow list of 31, Whisper recognises all
  /// of them, and the local LLM can converse in any of them once a pack teaches
  /// it. See [supportedLanguages] for why Chinese is deliberately absent.
  static const languageNames = {
    'ar': 'Arabic',
    'bg': 'Bulgarian',
    'cs': 'Czech',
    'da': 'Danish',
    'de': 'German',
    'el': 'Greek',
    'en': 'English',
    'es': 'Spanish',
    'et': 'Estonian',
    'fi': 'Finnish',
    'fr': 'French',
    'hi': 'Hindi',
    'hr': 'Croatian',
    'hu': 'Hungarian',
    'id': 'Indonesian',
    'it': 'Italian',
    'ja': 'Japanese',
    'ko': 'Korean',
    'lt': 'Lithuanian',
    'lv': 'Latvian',
    'nl': 'Dutch',
    'pl': 'Polish',
    'pt': 'Portuguese',
    'ro': 'Romanian',
    'ru': 'Russian',
    'sk': 'Slovak',
    'sl': 'Slovenian',
    'sv': 'Swedish',
    'tr': 'Turkish',
    'uk': 'Ukrainian',
    'vi': 'Vietnamese',
  };

  /// Language code → script family for validation.
  ///
  /// Only cjk / cyrillic / hangul / latin are distinguished by [ScriptCheck];
  /// the other families fall through to the generic "other" bucket, which is
  /// correct for Arabic, Greek and Devanagari text.
  static const scriptFamily = {
    'ar': 'arabic',
    'bg': 'cyrillic',
    'cs': 'latin',
    'da': 'latin',
    'de': 'latin',
    'el': 'greek',
    'en': 'latin',
    'es': 'latin',
    'et': 'latin',
    'fi': 'latin',
    'fr': 'latin',
    'hi': 'devanagari',
    'hr': 'latin',
    'hu': 'latin',
    'id': 'latin',
    'it': 'latin',
    'ja': 'cjk',
    'ko': 'hangul',
    'lt': 'latin',
    'lv': 'latin',
    'nl': 'latin',
    'pl': 'latin',
    'pt': 'latin',
    'ro': 'latin',
    'ru': 'cyrillic',
    'sk': 'latin',
    'sl': 'latin',
    'sv': 'latin',
    'tr': 'latin',
    'uk': 'cyrillic',
    'vi': 'latin',
  };

  /// Returns true if [lang] uses the same script family as one of our pair.
  bool isAllowedScript(String lang) {
    final family = scriptFamily[lang];
    if (family == null) return false;
    final targetFamily = scriptFamily[target];
    final nativeFamily = scriptFamily[native_];
    return family == targetFamily || family == nativeFamily;
  }

  /// Languages offered by the pair picker.
  ///
  /// This is the intersection of what all three on-device engines can do:
  /// Whisper (STT) handles roughly a hundred languages, Gemma (LLM) can be
  /// taught any language through a pack's prompts, but Supertonic 3 (TTS)
  /// supports exactly the 31 codes below. The narrowest one wins, so the list
  /// is the TTS set. Chinese is deliberately NOT offered: Gemma and Whisper
  /// handle it, but Supertonic 3 would read its text with the `na` fallback,
  /// which is not a supported language pair.
  static const supportedLanguages = [
    'ar',
    'bg',
    'cs',
    'da',
    'de',
    'el',
    'en',
    'es',
    'et',
    'fi',
    'fr',
    'hi',
    'hr',
    'hu',
    'id',
    'it',
    'ja',
    'ko',
    'lt',
    'lv',
    'nl',
    'pl',
    'pt',
    'ro',
    'ru',
    'sk',
    'sl',
    'sv',
    'tr',
    'uk',
    'vi',
  ];

  /// Order shown in the language pickers.
  ///
  /// The old built-in pairs come first, then the remaining languages by
  /// popularity rather than alphabetically. "I speak" starts with English;
  /// "I am learning" starts with Japanese, then follows the same order.
  static const _pickerLegacyOrder = [
    'en',
    'ru',
    'ja',
    'de',
    'es',
    'fr',
    'it',
    'ko',
    'pt',
  ];

  static const _pickerRestOrder = [
    'hi',
    'ar',
    'tr',
    'nl',
    'pl',
    'sv',
    'uk',
    'vi',
    'id',
    'el',
    'cs',
    'hu',
    'ro',
    'da',
    'fi',
    'bg',
    'hr',
    'lt',
    'lv',
    'sk',
    'sl',
    'et',
  ];

  /// Languages in the order used by the pair settings and onboarding pickers.
  static List<String> pickerOrder({required bool learning}) {
    final all = <String>[
      ..._pickerLegacyOrder,
      ..._pickerRestOrder,
    ];
    final first = learning ? 'ja' : 'en';
    return [
      first,
      ...all.where((c) => c != first),
    ];
  }

  factory LanguagePair.fromJson(Map<String, dynamic> json) => LanguagePair(
    target: json['target_lang'] as String? ?? 'ja',
    native_: json['native_lang'] as String? ?? 'en',
  );

  Map<String, dynamic> toJson() => {
    'target_lang': target,
    'native_lang': native_,
  };

  /// Front-matter for user.md.
  String toFrontMatter() =>
      '---\ntarget_lang: $target\nnative_lang: $native_\n---\n';
}
