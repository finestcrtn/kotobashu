// Word-boundary lookup engine (Phase 11) — the Yomitan core, ported.
//
// Yomitan's mechanism (translator.js + text-scanner.js): a tap fixes the START
// of a search, the source expands FORWARD through contiguous text, and a
// prefix-shrink loop tries the longest prefix first, keeping the longest
// source that resolves. We harden it for the user's requirement ("tap any
// single character → the FULL word") in two passes:
//
// 1) The search window is the maximal Japanese run containing the tap
//    (expanded BOTH directions), and a candidate must COVER the tapped
//    character — so tapping 強 in 勉強 still resolves 勉強 (or 勉強します,
//    whichever is the longest known term starting at the run edge that
//    spans the tap).
// 2) If nothing spanning the tap resolves, fall back to Yomitan's literal
//    scan direction: prefixes starting AT the tap (longest first) — so a tap
//    on へ in 東京タワーへ resolves the へ particle entry, and a tap on じ in
//    大丈夫です resolves じ, instead of missing outright.
//
// Lookups are exact-key on expression+reading (with dedup inside the store).
// Ranking mirrors Yomitan's placement of score BELOW match quality.
library;

import 'dictionary_data.dart';
import 'dictionary_store.dart';
import 'japanese_deinflector.dart';
import 'japanese_text.dart';

/// A resolved lookup: the matched [source] text at [start..end) plus ranked
/// entries.
class LookupResult {
  const LookupResult({
    required this.source,
    required this.start,
    required this.end,
    required this.entries,
  });

  final String source;
  final int start;
  final int end;
  final List<TermEntry> entries;

  /// Highest-ranked entry (the one the popup leads with).
  TermEntry get primary => entries.first;
}

class LookupEngine {
  const LookupEngine(this.store);
  final DictionaryStore store;

  /// Resolves the term under [tapIndex] in [text]. Returns null when the tap is
  /// not on a Japanese character or no term is found.
  LookupResult? resolve(String text, int tapIndex) {
    if (text.isEmpty || tapIndex < 0 || tapIndex >= text.length) return null;
    final run = japaneseRunContaining(text, tapIndex);
    if (run == null) return null;
    final start = run[0];
    final runEnd = run[1];
    final runLen = runEnd - start;
    // The matched term must CONTAIN the tapped character.
    final minLen = tapIndex - start + 1;

    // Pass 1: longest run-prefix that spans the tap (whole-word priority).
    for (var len = runLen; len >= minLen; len--) {
      final found = _match(text, start, start + len);
      if (found != null) return found;
    }
    // Pass 2: Yomitan's literal scan — longest prefix starting AT the tap
    // (particles, copulas, kana words that begin where the tap landed).
    for (var len = runEnd - tapIndex; len >= 1; len--) {
      final found = _match(text, tapIndex, tapIndex + len);
      if (found != null) return found;
    }
    return null;
  }

  /// Exact-key lookup of `text[start..end)`; tries deinflected variants
  /// (知りたい → 知る) when the surface form itself misses. Returns null when
  /// nothing resolves.
  LookupResult? _match(String text, int start, int end) {
    final source = text.substring(start, end);
    // Try surface form and its deinflected variants (BFS order, original first).
    for (final candidate in deinflect(source)) {
      final entries = store.findBySurface(candidate);
      if (entries.isEmpty) continue;
      // Keep source as the original tapped substring (so the popup anchor
      // covers what the user touched), but entries from the deinflected hit.
      // Rank against the deinflected candidate — surface match means the
      // dictionary headword equals the deinflected form.
      return LookupResult(
        source: source,
        start: start,
        end: end,
        entries: rank(entries, candidate),
      );
    }
    return null;
  }

  /// Yomitan-style ranking (simplified for one installed dictionary):
  /// 1) the term's EXPRESSION equals the source surface (vs. a reading-only
  ///    hit), 2) bank score desc, 3) longer headword first, 4) richer
  ///    definition list first, 5) deterministic text tiebreak.
  static List<TermEntry> rank(List<TermEntry> entries, String source) {
    final sorted = [...entries];
    sorted.sort((a, b) {
      final aSurface = a.expression == source;
      final bSurface = b.expression == source;
      if (aSurface != bSurface) return aSurface ? -1 : 1;
      if (a.score != b.score) return a.score > b.score ? -1 : 1;
      if (a.expression.length != b.expression.length) {
        return b.expression.length - a.expression.length;
      }
      if (a.glossary.length != b.glossary.length) {
        return b.glossary.length - a.glossary.length;
      }
      return a.expression.compareTo(b.expression);
    });
    return sorted;
  }
}