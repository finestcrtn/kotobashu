import 'lookup_engine.dart';

/// Maps a tap in a full sentence to the word (and its local dictionary gloss)
/// that should be sent to the translation API.
///
/// Implemented by [LookupEngine], which uses Yomitan headwords as the lexicon.
/// An interface so the API backend can be tested without a real 600 MB database.
abstract class WordBoundaryOracle {
  LookupResult? resolve(String text, int tapIndex);
}
