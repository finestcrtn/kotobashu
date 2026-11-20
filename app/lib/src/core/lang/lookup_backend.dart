/// How a language pair resolves a tapped word.
///
/// There are exactly two backends. The enum replaces the old format flag so the
/// "two lookup modes" architecture survives, but the second mode is now a
/// translation service instead of a bundled lexicon.
enum LookupBackend {
  /// A local Yomitan v3 dictionary, imported into SQLite at first launch.
  /// Fully offline. This is the behaviour every pre-existing pair uses.
  dictionary,

  /// No bundled dictionary: look the word up through the MyMemory translation
  /// API, with an on-device cache so a repeated tap costs no network call.
  /// Used by pairs that ship no dictionary and by custom pairs.
  myMemory;

  String get label => switch (this) {
    LookupBackend.dictionary => 'local dictionary',
    LookupBackend.myMemory => 'online translation',
  };
}
