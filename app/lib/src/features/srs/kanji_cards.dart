// Dynamic kanji review cards derived from the Japanese vocabulary deck.
//
// Every distinct kanji found in a Japanese card becomes one review card: the
// front is the single kanji, and the back lists every deck word containing it
// plus the normal dictionary lookup for that kanji. Nothing is stored in the
// cards table — the list and its word backings are rebuilt from the deck, so
// adding or removing a word updates the kanji card automatically.
library;

import '../lookup/japanese_text.dart';
import 'srs_card.dart';
import 'srs_store.dart';

/// The distinct kanji characters in [word], in first-appearance order.
List<String> kanjiInWord(String word) {
  final out = <String>[];
  final seen = <String>{};
  for (final r in word.runes) {
    if (!isKanjiChar(r)) continue;
    final ch = String.fromCharCode(r);
    if (seen.add(ch)) out.add(ch);
  }
  return out;
}

/// Map of each kanji to the distinct Japanese deck words that contain it.
///
/// Only Japanese vocabulary cards are considered (the same cards as the
/// "Japanese cards" study filter; "How to say" phrases are excluded). Words
/// are deduplicated per kanji, so two cards with the same word never repeat on
/// a kanji card's back.
Map<String, List<String>> collectKanjiWords(Iterable<SrsCard> cards) {
  final wordsByKanji = <String, List<String>>{};
  final seenWords = <String, Set<String>>{};
  for (final card in cards) {
    if (card.languageCode != 'ja') continue;
    if (card.category != SrsCardCategory.vocabulary) continue;
    final expression = card.expression;
    for (final kanji in kanjiInWord(expression)) {
      final words = wordsByKanji.putIfAbsent(kanji, () => <String>[]);
      if (seenWords.putIfAbsent(kanji, () => <String>{}).add(expression)) {
        words.add(expression);
      }
    }
  }
  return wordsByKanji;
}

/// Rebuild the current kanji → words map from the store.
Map<String, List<String>> kanjiWordsInStore(SrsStore store) =>
    collectKanjiWords(store.allCards());

/// One derived review card per distinct kanji in the Japanese deck.
List<SrsCard> buildKanjiCards(SrsStore store) {
  final map = kanjiWordsInStore(store);
  final now = DateTime.now().millisecondsSinceEpoch;
  var id = 0;
  return [
    for (final kanji in map.keys)
      SrsCard(
        // Derived cards are never persisted; negative ids keep them distinct
        // from real deck cards and from each other.
        id: -(++id),
        expression: kanji,
        reading: '',
        glossesJson: '',
        contextSentence: '',
        createdAt: now,
        due: now,
        state: SrsCardState.newCard,
        interval: 0,
        ease: 2.5,
        reps: 0,
        lapses: 0,
        remainingSteps: 2,
        languageCode: 'ja',
      ),
  ];
}
