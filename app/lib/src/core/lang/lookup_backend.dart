/// How a language pair resolves a tapped word.
///
/// There are three backends. The first two are properties of the pack; the
/// third is a USER choice for pairs that ship no dictionary, so a high-end
/// device can trade latency for an accurate, context-aware translation.
enum LookupBackend {
  /// A local Yomitan v3 dictionary, imported into SQLite at first launch.
  /// Fully offline. This is the behaviour every pre-existing pair uses.
  dictionary,

  /// No bundled dictionary: look the word up through Google Translate, with an
  /// on-device cache so a repeated tap costs no network call. Used by pairs
  /// that ship no dictionary and by custom pairs.
  google,

  /// No bundled dictionary and the user opted into the local LLM: a hidden
  /// tool translates the tapped word using the message it came from. A pack
  /// still declares `google`; this value is selected at runtime by config.
  llm;

  String get label => switch (this) {
    LookupBackend.dictionary => 'local dictionary',
    LookupBackend.google => 'online translation',
    LookupBackend.llm => 'local LLM lookup',
  };
}
