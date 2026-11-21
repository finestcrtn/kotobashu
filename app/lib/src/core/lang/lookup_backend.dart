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

/// The backend a pack actually uses at runtime.
///
/// A user-created ("discovered") pack has no Dart-side flag, so its default is
/// the translation API. Dropping a Yomitan zip into its `dictionaries/` folder
/// is the documented way to give it offline lookup — and that promise was
/// broken while the pack kept reporting `google`. With [hasLocalDictionary]
/// true the pack switches to the local dictionary; the API/LLM choice in
/// settings then applies only when there is no zip, which is the same rule a
/// shipped pack follows.
///
/// Shipped packs pass their declared backend through unchanged: for them the
/// flag IS the contract, and a stray file in their folder must not silently
/// change how taps are resolved.
LookupBackend effectiveLookupBackend({
  required LookupBackend declared,
  required bool hasLocalDictionary,
}) =>
    hasLocalDictionary ? LookupBackend.dictionary : declared;
