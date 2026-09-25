/// Represents the two languages the user works with: target (learning) and
/// native (already speaks). Used by script check, cascade, and brain prompt.
class LanguagePair {
  final String target;
  final String native_;
  const LanguagePair({required this.target, required this.native_});

  Set<String> get allowlist => {target, native_};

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

  @override
  String toString() => 'LanguagePair(target=$target, native=$native_)';
}
