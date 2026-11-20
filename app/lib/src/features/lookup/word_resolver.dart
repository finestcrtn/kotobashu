import 'lookup_engine.dart';

/// A tapped word, with its character range in the source text.
typedef TappedWord = ({String word, int start, int end});

/// The common surface for the two lookup backends.
///
/// [LookupEngine] keeps its synchronous `resolve` for local dictionaries and
/// implements this interface by returning immediately. The translation API
/// backend can only answer asynchronously, so its synchronous method returns
/// null (or a cached hit) and the real work happens in [resolveAsync].
abstract class WordResolver {
  /// A result available without waiting, or null.
  LookupResult? resolveSync(String text, int tapIndex);

  /// The authoritative lookup. Completes immediately for local dictionaries.
  Future<LookupResult?> resolveAsync(String text, int tapIndex);

  /// True only for backends that need a network round-trip on a cache miss, so
  /// the host can show a card with a spinner immediately.
  bool get showsLoadingCard => false;

  /// A cached negative result: this word is known to have no definition, so the
  /// host should stay silent instead of opening a card again.
  bool isKnownMiss(String text, int tapIndex) => false;
}
