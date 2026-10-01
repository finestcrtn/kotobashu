import '../stt/language_pair.dart';
import '../stt/script_check.dart';

/// The behavioural rules that depend on WHICH language is being learned.
///
/// These were the last `== 'ja'`-equivalent checks in the app, and they are the
/// reason a second language cannot work without them: the translate chip appears
/// on bubbles containing kana or kanji, the corrections tool refuses to run on a
/// message with no Japanese in it, and whisper is checked against a blocklist of
/// Japanese stock phrases. A Russian pack with the Japanese rules does not
/// degrade — it offers a translate button on every bubble and then makes an LLM
/// call that cannot succeed.
///
/// A pack supplies its own; a pack with none gets the shipped eng-jp rules,
/// because "no checks" is a silent failure: the app would offer a chip that
/// never produces a translation, and the corrections tool would run an expensive
/// call on English text to conclude there is nothing to correct.
class PackChecks {
  const PackChecks({
    required this.target,
    required this.native,
    this.romajiPatterns = const [],
    this.hallucinationBlocklist = const [],
    this.approvalWords = const {},
    this.suggestionPhrases = const [],
  });

  /// The shipped checks for a pair, falling back to the eng-jp rules for any pair
  /// that has none of its own.
  factory PackChecks.forTarget(String target, String native) {
    if (target == 'ja' && native == 'en') return engJp;
    return PackChecks(
      target: target,
      native: native,
      // Deliberately the ja lists: the STT blocklist is a set of phrases WHISPER
      // emits when it hears nothing, which are drawn from its TRAINING DATA and
      // are largely the same in every language ("thanks for watching",
      // "продолжение следует" is already in the ja list). The romaji list is
      // genuinely ja-specific and is simply inert for a non-ja target, because
      // [hasAnyTarget] gates on the target script before it is consulted.
      romajiPatterns: engJp.romajiPatterns,
      hallucinationBlocklist: engJp.hallucinationBlocklist,
      approvalWords: engJp.approvalWords,
      suggestionPhrases: engJp.suggestionPhrases,
    );
  }

  static const PackChecks engJp = PackChecks(
    target: 'ja',
    native: 'en',
    romajiPatterns: defaultRomajiPatterns,
    hallucinationBlocklist: defaultHallucinationBlocklist,
    approvalWords: defaultApprovalWords,
    suggestionPhrases: defaultSuggestionPhrases,
  );

  final String target;
  final String native;

  /// Transcripts that are Japanese spoken but written in Latin letters. Whisper
  /// does this when its language hint is wrong, and the result looks like a valid
  /// English sentence to everything downstream.
  final List<String> romajiPatterns;

  /// Phrases WHISPER emits from silence or noise. Not a language feature — a
  /// quirk of the model's training data — but it is stored per pack because a
  /// pack is where a user would go to add their own, and because a future model
  /// trained differently will hallucinate different phrases.
  final List<String> hallucinationBlocklist;

  /// Words that mean "yes" when the user is asked to approve a scenario.
  ///
  /// The shipped set is English plus three Japanese ones, and that is exactly why
  /// it has to be per pack: these ARE the target language. Left as a constant, a
  /// Russian pack classifies "да" as a bare topic pick, and every approval takes
  /// the suggest path — a roleplay that never starts the scenario it proposed.
  final Set<String> approvalWords;

  /// Phrases that mean the user is SUGGESTING a scene rather than approving one.
  /// Folded, punctuation-stripped, apostrophe-free ("let s do a").
  final List<String> suggestionPhrases;

  /// Does [text] contain the TARGET language, by script?
  ///
  /// This is the gate for two LLM calls that must not be made: translate
  /// (nothing to translate) and corrections (nothing to correct). It is
  /// measured by the app, not the model, so it must be right for the pair.
  ///
  /// Note the kana/kanji split: `ScriptCheck.scriptFamily` buckets both as
  /// `cjk`, which is correct for "is this the right script family" and WRONG
  /// here, so Japanese is special-cased rather than looked up by family. A
  /// Chinese pack cannot use this method — Han and kanji are the same code
  /// points and nothing in the profile separates them.
  bool hasAnyTarget(String text) {
    if (text.isEmpty) return false;
    final p = ScriptCheck.profileOf(text);
    return switch (LanguagePair.scriptFamily[target]) {
      'cjk' => target == 'ja' ? (p.kana > 0 || p.kanji > 0) : p.kanji > 0,
      'cyrillic' => p.cyrillic > 0,
      'hangul' => p.hangul > 0,
      'latin' => p.latin > 0,
      // An unknown family must not gate everything off, or no tool ever runs.
      _ => p.other > 0,
    };
  }

  /// The shipped romaji patterns, moved here verbatim from the private list in
  /// `stt/hallucination.dart`.
  static const List<String> defaultRomajiPatterns = [
    'ohio', 'ohayou', 'konnichiwa', 'konbanwa', 'sayonara',
    'arigatou', 'sumimasen', 'gomennasai', 'itadakimasu',
    'gochisousama', 'desu', 'masu', 'deshita', 'mashita',
    'watashi', 'anata', 'kore', 'sore', 'are',
    'nani', 'doko', 'itsu', 'doushite', 'wakarimasen',
    'hai', 'iie', 'chotto', 'daijoubu', 'okagesama',
    'gozaimasu', 'onegaishimasu', 'yoroshiku', 'dozo',
    'tadaima', 'okaeri', 'ittekimasu', 'itterasshai',
    'oyasumi', 'ohayou', 'konnichiwa',
    'cafe', 'menu', 'coffee',
  ];

  /// The shipped approval words, moved here verbatim from the hoisted consts in
  /// `roleplay_tools.dart`.
  static const Set<String> defaultApprovalWords = {
    'yes', 'yeah', 'yep', 'yup', 'ok', 'okay', 'alright', 'go', 'good',
    'sure', 'perfect', 'start', 'approve', 'begin', 'great', 'fine', 'nice',
    'agreed', 'deal', 'done',
    'はい', 'いいよ', 'うん',
  };

  /// The shipped suggestion phrases, moved here verbatim.
  ///
  /// Folded form: punctuation (incl. apostrophes) became spaces, so entries are
  /// written apostrophe-free ("let s do a" matches "let's do a"). The list has
  /// always had duplicates, because the order was measured rather than
  /// deduplicated; they are kept so the file matches what shipped.
  static const List<String> defaultSuggestionPhrases = [
    'let s do a', 'let s do an', 'lets do a', 'lets do an',
    'how about', 'what about', 'instead', 'we could',
    'let s pretend', 'lets pretend', 'i want', 'i d like', 'i would like',
    'let s roleplay', 'lets roleplay', 'let s go to', 'lets go to',
    'go to a', 'go to the', 'would be fun', 'scene',
    'another scenario', 'my own',
  ];

  /// The shipped whisper blocklist, moved here verbatim. Note it already spans
  /// three languages (Japanese, English, Russian) because that is what whisper
  /// emits.
  static const List<String> defaultHallucinationBlocklist = [
    'ご視聴ありがとうございました',
    'ご視聴ありがとうございます',
    'チャンネル登録',
    'おやすみなさい',
    'thank you for watching',
    'subtitles by',
    'thanks for watching',
    'продолжение следует',
    'subscribe',
  ];
}
