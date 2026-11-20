// Local-LLM lookup backend: a context-aware alternative to the Google API.
//
// The resolver owns the same UI contract as the API backend (instant spinner
// card, cached hits, negative results, POS + senses), but the answer comes from
// the hidden word-lookup tool instead of a web request. It uses a SEPARATE
// cache file so Google and LLM answers can never overwrite each other.
//
// Cache keys include a hash of the sentence: the whole point of this backend is
// that a word can mean different things in different messages, so a cached
// answer from another sentence must not be reused.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/brain/lookup_reply.dart';
import '../../core/debug/debug_log.dart';
import 'boundary_oracle.dart';
import 'dictionary_data.dart';
import 'japanese_text.dart';
import 'lookup_engine.dart';
import 'word_resolver.dart';

const String kLlmNotTargetCacheKey = '@notTarget';

/// Produces the answer for one tapped word. Supplied by the host so the
/// resolver stays testable without a running model.
typedef WordLookupCall = Future<WordLookupAnswer?> Function(
  String word,
  String sentence,
);

/// Thrown by the host when a turn boundary cancelled the call. A cancelled
/// lookup is NOT a negative result and must never be cached as one.
class LookupCancelled implements Exception {}

class _Cached {
  const _Cached(this.translations, this.createdAt, {this.pos, this.reading});
  final List<String> translations;
  final int createdAt;
  final String? pos;
  final String? reading;
}

class LlmLookupResolver implements WordResolver {
  LlmLookupResolver({
    required this.langPair,
    required this.languageName,
    required this.cacheFile,
    required this.lookup,
    this.boundaryEngine,
    this.maxEntries = 3000,
    this.ttl = const Duration(days: 30),
  }) {
    _taps = WordTapFinder(boundaryEngine?.resolve);
  }

  /// `target|native`, e.g. `ja|ru`.
  final String langPair;
  final String languageName;
  final File cacheFile;
  final WordLookupCall lookup;

  /// Yomitan headword boundaries for no-space targets (Japanese).
  final WordBoundaryOracle? boundaryEngine;

  final int maxEntries;
  final Duration ttl;

  late final WordTapFinder _taps;
  final Map<String, _Cached> _cache = {};
  final Map<String, dynamic> _allBuckets = {};
  final Map<String, Map<String, int>> _notTarget = {};
  bool _loaded = false;

  String get targetCode => langPair.split('|').first;

  @override
  bool get showsLoadingCard => true;

  @override
  TappedWord? tappedAt(String text, int tapIndex) {
    final info = _taps.find(text, tapIndex);
    return info.tapped.word.isEmpty ? null : info.tapped;
  }

  String _key(String word) => word.toLowerCase();

  /// Context-scoped key. A slow, accurate answer is only valid for the sentence
  /// it was produced from; curated function-word answers use the plain key.
  String _contextKey(String word, String sentence) =>
      '${_key(word)}@${_hash(sentence.trim())}';

  int _hash(String s) {
    var h = 0x811c9dc5;
    for (final unit in s.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  Future<void> loadCache() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (!cacheFile.existsSync()) return;
      final decoded = jsonDecode(await cacheFile.readAsString());
      if (decoded is! Map) return;
      decoded.forEach((key, value) {
        final name = key.toString();
        if (name == kLlmNotTargetCacheKey) {
          if (value is! Map) return;
          value.forEach((target, words) {
            if (words is! Map) return;
            final bucket = _notTarget.putIfAbsent(target.toString(), () => {});
            words.forEach((word, ts) {
              if (ts is int) bucket[word.toString().toLowerCase()] = ts;
            });
          });
          return;
        }
        _allBuckets[name] = value;
        if (name != langPair || value is! Map) return;
        value.forEach((word, entry) {
          if (entry is! Map) return;
          final list = entry['translations'];
          final ts = entry['ts'];
          if (list is List && ts is int) {
            final pos = entry['pos'];
            final reading = entry['reading'];
            _cache[word.toString()] = _Cached(
              list.whereType<String>().toList(),
              ts,
              pos: pos is String && pos.isNotEmpty ? pos : null,
              reading: reading is String && reading.isNotEmpty ? reading : null,
            );
          }
        });
      });
    } catch (e) {
      DebugLog.log('LLM-LOOKUP-CACHE', 'could not read cache: $e');
    }
  }

  /// Curated function words (same seed file the API backend uses) are stored
  /// under the plain-word key so they answer in any sentence.
  Future<int> seedTranslations(Map<String, List<String>> seeds) async {
    var added = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    seeds.forEach((word, translations) {
      final key = _key(word);
      if (_cache.containsKey(key) || translations.isEmpty) return;
      _cache[key] = _Cached(translations, now);
      added++;
    });
    if (added > 0) await _saveCache();
    return added;
  }

  _Cached? _hit(String contextKey, String plainKey) {
    final ctx = _cache[contextKey];
    if (ctx != null && !_expired(ctx) && ctx.translations.isNotEmpty) return ctx;
    final plain = _cache[plainKey];
    if (plain != null && !_expired(plain) && plain.translations.isNotEmpty) {
      return plain;
    }
    return null;
  }

  bool _miss(String contextKey, String plainKey) {
    for (final key in [contextKey, plainKey]) {
      final hit = _cache[key];
      if (hit != null && !_expired(hit) && hit.translations.isEmpty) return true;
    }
    final targetMiss = _notTarget[targetCode]?[plainKey];
    return targetMiss != null && !_tsExpired(targetMiss);
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) {
    final info = _taps.find(text, tapIndex);
    if (info.tapped.word.isEmpty) return null;
    final hit = _hit(_contextKey(info.tapped.word, text), info.key);
    if (hit == null) return null;
    return _build(info.tapped, hit.translations, hit.pos, reading: hit.reading);
  }

  @override
  bool isKnownMiss(String text, int tapIndex) {
    final info = _taps.find(text, tapIndex);
    if (info.tapped.word.isEmpty) return false;
    return _miss(_contextKey(info.tapped.word, text), info.key);
  }

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async {
    final info = _taps.find(text, tapIndex);
    final tapped = info.tapped;
    if (tapped.word.isEmpty) return null;
    final ctxKey = _contextKey(tapped.word, text);
    final hit = _hit(ctxKey, info.key);
    if (hit != null) {
      return _build(tapped, hit.translations, hit.pos, reading: hit.reading);
    }
    if (_miss(ctxKey, info.key)) return null;

    try {
      final answer = await lookup(tapped.word, text);
      if (answer == null) {
        // Native-language tap or a word with no useful translation: stay
        // silent, exactly like the translation tool's native-only gate.
        _cache[ctxKey] = _Cached(const [], DateTime.now().millisecondsSinceEpoch);
        _prune();
        await _saveCache();
        return null;
      }
      final senses = <String>[answer.meaning, ...answer.alternatives];
      _cache[ctxKey] = _Cached(
        senses,
        DateTime.now().millisecondsSinceEpoch,
        pos: answer.pos,
        reading: answer.reading,
      );
      _prune();
      await _saveCache();
      return _build(
        tapped,
        senses,
        answer.pos,
        reading: answer.reading,
      );
    } on LookupCancelled {
      // A new turn cancelled this lookup. Stay silent; do not cache a miss.
      return null;
    } catch (e) {
      DebugLog.log('LLM-LOOKUP', 'failed for ${tapped.word}: $e');
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'Local lookup failed — try again',
      );
    }
  }

  LookupResult _build(
    TappedWord tapped,
    List<String> senses,
    String? pos, {
    String? reading,
  }) {
    final tag = pos?.trim();
    // The prompt asks for a reading always, which is simpler and more reliable
    // than making the model detect kanji. Show it as furigana only where it is
    // useful: a Japanese target and a headword that actually contains kanji.
    final ruby = targetCode == 'ja' &&
            tapped.word.runes.any(isKanjiChar) &&
            reading != null &&
            reading.isNotEmpty
        ? reading
        : '';
    final entry = TermEntry(
      expression: tapped.word,
      reading: ruby,
      definitionTags: tag ?? '',
      rules: '',
      score: 0,
      glossary: [
        if (tag != null && tag.isNotEmpty) TextGloss('$tag:'),
        ...senses.where((s) => s.trim().isNotEmpty).map(TextGloss.new),
      ],
      sequence: 0,
      termTags: '',
      dictionary: 'Local LLM',
    );
    return LookupResult(
      source: tapped.word,
      start: tapped.start,
      end: tapped.end,
      entries: [entry],
    );
  }

  bool _expired(_Cached entry) => _tsExpired(entry.createdAt);

  bool _tsExpired(int ts) =>
      DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts)) > ttl;

  void _prune() {
    if (_cache.length <= maxEntries) return;
    final sorted = _cache.entries.toList()
      ..sort((a, b) => a.value.createdAt.compareTo(b.value.createdAt));
    for (final e in sorted.take(_cache.length - maxEntries)) {
      _cache.remove(e.key);
    }
  }

  Future<void> _saveCache() async {
    try {
      final bucket = <String, dynamic>{};
      _cache.forEach((key, value) {
        bucket[key] = {
          'translations': value.translations,
          'ts': value.createdAt,
          if (value.pos != null) 'pos': value.pos,
          if (value.reading != null) 'reading': value.reading,
        };
      });
      _allBuckets[langPair] = bucket;
      final notTargetRoot = <String, dynamic>{};
      _notTarget.forEach((target, words) {
        notTargetRoot[target] = Map<String, int>.from(words);
      });
      _allBuckets[kLlmNotTargetCacheKey] = notTargetRoot;
      final tmp = File('${cacheFile.path}.tmp');
      await tmp.writeAsString(jsonEncode(_allBuckets), flush: true);
      await cacheFile.parent.create(recursive: true);
      await tmp.rename(cacheFile.path);
    } catch (e) {
      DebugLog.log('LLM-LOOKUP-CACHE', 'could not save cache: $e');
    }
  }

  void dispose() {
    // The LLM client is owned by the chat page; nothing to release here.
  }
}
