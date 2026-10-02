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
      other is LanguagePair && other.target == target && other.native_ == native_;

  @override
  int get hashCode => Object.hash(target, native_);

  /// Language code → human-readable name.
  static const languageNames = {
    'ja': 'Japanese',
    'en': 'English',
    'ru': 'Russian',
    'es': 'Spanish',
    'fr': 'French',
    'de': 'German',
    'zh': 'Chinese',
    'ko': 'Korean',
    'pt': 'Portuguese',
  };

  /// Language code → script family for validation.
  static const scriptFamily = {
    'ja': 'cjk',
    'en': 'latin',
    'ru': 'cyrillic',
    'es': 'latin',
    'fr': 'latin',
    'de': 'latin',
    'zh': 'cjk',
    'ko': 'hangul',
    'pt': 'latin',
  };

  /// Returns true if [lang] uses the same script family as one of our pair.
  bool isAllowedScript(String lang) {
    final family = scriptFamily[lang];
    if (family == null) return false;
    final targetFamily = scriptFamily[target];
    final nativeFamily = scriptFamily[native_];
    return family == targetFamily || family == nativeFamily;
  }

  /// Supported languages for the picker.
  static const supportedLanguages = ['ja', 'en', 'ru', 'es', 'fr', 'de', 'zh', 'ko', 'pt'];

  factory LanguagePair.fromJson(Map<String, dynamic> json) => LanguagePair(
    target: json['target_lang'] as String? ?? 'ja',
    native_: json['native_lang'] as String? ?? 'en',
  );

  Map<String, dynamic> toJson() => {
    'target_lang': target,
    'native_lang': native_,
  };

  /// Front-matter for user.md.
  String toFrontMatter() => '---\ntarget_lang: $target\nnative_lang: $native_\n---\n';
}
