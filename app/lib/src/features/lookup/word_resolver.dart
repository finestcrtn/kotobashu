import 'lookup_engine.dart';
import 'lookup_text.dart';

/// A tapped word, with its character range in the source text.
typedef TappedWord = ({String word, int start, int end});

/// Maps a tap to the word that should be looked up.
///
/// Shared by the Google backend and the local-LLM backend so the two can
/// never drift: both must send the same headword and highlight the same span.
/// The oracle is passed as a function rather than as [WordBoundaryOracle] to
/// avoid an import cycle (`boundary_oracle` → `lookup_engine` → this file).
class WordTapFinder {
  const WordTapFinder(this.resolveWithOracle);

  /// `LookupEngine.resolve` for no-space targets (Japanese), otherwise null.
  final LookupResult? Function(String text, int tapIndex)? resolveWithOracle;

  /// The headword covering a tap, plus its lowercase cache key.
  ///
  /// Without an oracle the Unicode word-character run is used. With one, the
  /// popup spans the real dictionary headword (so a conjugated Japanese verb
  /// highlights 食べる, not the whole clause).
  ({TappedWord tapped, String key}) find(String text, int tapIndex) {
    final oracle = resolveWithOracle;
    if (oracle == null) {
      final t = tappedWord(text, tapIndex);
      if (t == null) {
        return (
          tapped: (word: '', start: tapIndex, end: tapIndex),
          key: '',
        );
      }
      return (tapped: t, key: t.word.toLowerCase());
    }
    final r = oracle(text, tapIndex);
    if (r == null) {
      // Native-language text and punctuation are not lookup targets.
      return (
        tapped: (word: '', start: tapIndex, end: tapIndex),
        key: '',
      );
    }
    final t = (word: r.source, start: r.start, end: r.end);
    return (tapped: t, key: t.word.toLowerCase());
  }
}

/// The common surface for the three lookup backends.
///
/// [LookupEngine] keeps its synchronous `resolve` for local dictionaries and
/// implements this interface by returning immediately. Both translation
/// backends (Google and the local LLM) can only answer asynchronously, so their
/// synchronous method returns a cached hit and the real work happens in
/// [resolveAsync].
abstract class WordResolver {
  /// A result available without waiting, or null.
  LookupResult? resolveSync(String text, int tapIndex);

  /// The authoritative lookup. Completes immediately for local dictionaries.
  Future<LookupResult?> resolveAsync(String text, int tapIndex);

  /// True only for backends that answer after a delay, so the host can show a
  /// card with a spinner immediately.
  bool get showsLoadingCard => false;

  /// A cached negative result: this word is known to have no definition, so the
  /// host should stay silent instead of opening a card again.
  bool isKnownMiss(String text, int tapIndex) => false;

  /// The word covered by a tap, for the spinner card's label and anchor.
  ///
  /// Backends with a boundary oracle must override this; otherwise a Japanese
  /// tap would briefly highlight the whole clause before the real answer.
  TappedWord? tappedAt(String text, int tapIndex) => null;
}
