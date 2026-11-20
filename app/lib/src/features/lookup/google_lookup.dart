// Translation-API lookup backend.
//
// Used only by pairs that ship no dictionary (ru-jp, en-de, custom pairs). A
// tap opens a card immediately; the answer fills it in when the request
// finishes, and both positive and negative results are cached so the next tap
// is instant and works offline. Japanese taps first go through the shared
// Yomitan lexicon to find the headword, because Japanese has no word spaces.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/debug/debug_log.dart';
import 'boundary_oracle.dart';
import 'dictionary_data.dart';
import 'google_translation.dart';
import 'lookup_engine.dart';
import 'lookup_text.dart';
import 'word_resolver.dart';

/// Reserved key in the shared cache file for target-language-scoped misses.
const String kNotTargetCacheKey = '@notTarget';

/// One curated answer from a pack's `translation_seed.json`.
class TranslationSeed {
  const TranslationSeed(this.translations, {this.pos});

  final List<String> translations;
  final String? pos;
}

/// Parses a pack's curated function-word seed file. Malformed rows are skipped
/// rather than failing the whole pack.
Map<String, TranslationSeed> parseTranslationSeed(Object? decoded) {
  final out = <String, TranslationSeed>{};
  if (decoded is! Map) return out;
  final words = decoded['words'];
  if (words is! Map) return out;
  words.forEach((key, value) {
    if (key is! String || key.trim().isEmpty || value is! Map) return;
    final list = value['translations'];
    if (list is! List) return;
    final translations = list.whereType<String>().map((s) => s.trim()).toList()
      ..removeWhere((s) => s.isEmpty);
    if (translations.isEmpty) return;
    final pos = value['pos'];
    out[key] = TranslationSeed(
      translations,
      pos: pos is String && pos.isNotEmpty ? pos : null,
    );
  });
  return out;
}

class _Cached {
  const _Cached(this.translations, this.createdAt, {this.partOfSpeech});
  final List<String> translations;
  final int createdAt;
  final String? partOfSpeech;
}

class GoogleLookupResolver implements WordResolver {
  GoogleLookupResolver({
    required this.langPair,
    required this.languageName,
    required this.cacheFile,
    GoogleFetcher? fetcher,
    this.boundaryEngine,
    this.maxEntries = 3000,
    this.ttl = const Duration(days: 30),
  }) : _fetcher = fetcher ?? HttpGoogleFetcher();

  /// `target|native`, e.g. `ja|ru` — target first, native second.
  final String langPair;
  final String languageName;
  final File cacheFile;
  final GoogleFetcher _fetcher;

  /// For no-space targets (Japanese), maps a tap to the full headword so the
  /// API never receives a whole clause. Only set for API pairs with no bundled
  /// dictionary: eng-jp resolves both boundaries and meaning locally.
  final WordBoundaryOracle? boundaryEngine;

  final int maxEntries;
  final Duration ttl;

  final Map<String, _Cached> _cache = {};
  final Map<String, dynamic> _allBuckets = {};
  final Map<String, Map<String, int>> _notTarget = {};

  bool _loaded = false;

  String get targetCode => langPair.split('|').first;

  @override
  bool get showsLoadingCard => true;

  /// The headword covering a tap. With a boundary oracle the popup spans that
  /// headword; without one the Unicode word-character run is used.
  ({TappedWord tapped, String query, String key}) _tapInfo(
    String text,
    int tapIndex,
  ) {
    final engine = boundaryEngine;
    if (engine == null) {
      final t = tappedWord(text, tapIndex);
      if (t == null)
        return (
          tapped: (word: '', start: tapIndex, end: tapIndex),
          query: '',
          key: '',
        );
      return (tapped: t, query: t.word, key: _key(t.word));
    }
    final r = engine.resolve(text, tapIndex);
    if (r == null) {
      // Native-language text and punctuation are not lookup targets.
      return (
        tapped: (word: '', start: tapIndex, end: tapIndex),
        query: '',
        key: '',
      );
    }
    final t = (word: r.source, start: r.start, end: r.end);
    return (tapped: t, query: t.word, key: _key(t.word));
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
        if (name == kNotTargetCacheKey) {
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
            _cache[word.toString()] = _Cached(
              list.whereType<String>().toList(),
              ts,
              partOfSpeech: pos is String && pos.isNotEmpty ? pos : null,
            );
          }
        });
      });
    } catch (e) {
      DebugLog.log('TRANSLATE-CACHE', 'could not read cache: $e');
    }
  }

  /// Merges curated answers into this pair's cache. Only words that are NOT
  /// already cached are added, so a user's own edits and previous API answers
  /// always win. Returns how many were added.
  Future<int> seedTranslations(Map<String, TranslationSeed> seeds) async {
    var added = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    seeds.forEach((word, seed) {
      final key = _key(word);
      if (_cache.containsKey(key)) return;
      _cache[key] = _Cached(seed.translations, now, partOfSpeech: seed.pos);
      added++;
    });
    if (added > 0) await _saveCache();
    return added;
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) {
    final info = _tapInfo(text, tapIndex);
    if (info.tapped.word.isEmpty) return null;
    final hit = _cache[info.key];
    if (hit == null || _expired(hit) || hit.translations.isEmpty) return null;
    return _build(info.tapped, hit.translations, hit.partOfSpeech);
  }

  @override
  bool isKnownMiss(String text, int tapIndex) {
    final info = _tapInfo(text, tapIndex);
    if (info.tapped.word.isEmpty) return false;
    final hit = _cache[info.key];
    if (hit != null && !_expired(hit) && hit.translations.isEmpty) return true;
    final targetMiss = _notTarget[targetCode]?[info.key];
    return targetMiss != null && !_tsExpired(targetMiss);
  }

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async {
    final info = _tapInfo(text, tapIndex);
    final tapped = info.tapped;
    if (tapped.word.isEmpty) return null;
    final key = info.key;
    final cached = _cache[key];
    if (cached != null && !_expired(cached)) {
      return cached.translations.isEmpty
          ? LookupResult.noDefinition(
              tapped.word,
              tapped.start,
              tapped.end,
              languageName,
            )
          : _build(tapped, cached.translations, cached.partOfSpeech);
    }
    final targetMiss = _notTarget[targetCode]?[key];
    if (targetMiss != null && !_tsExpired(targetMiss)) {
      return LookupResult.noDefinition(
        tapped.word,
        tapped.start,
        tapped.end,
        languageName,
      );
    }

    try {
      final translated = await _fetcher.fetch(info.query, langPair);
      final translations = _clean(translated, info.query);
      if (translations.isEmpty) {
        final now = DateTime.now().millisecondsSinceEpoch;
        _cache[key] = _Cached(const [], now);
        if (_isEcho(translated.primary, info.query)) {
          _notTarget.putIfAbsent(targetCode, () => {})[key] = now;
        }
        _prune();
        await _saveCache();
        return LookupResult.noDefinition(
          tapped.word,
          tapped.start,
          tapped.end,
          languageName,
        );
      }
      _cache[key] = _Cached(
        translations,
        DateTime.now().millisecondsSinceEpoch,
        partOfSpeech: translated.partOfSpeech,
      );
      _prune();
      await _saveCache();
      return _build(tapped, translations, translated.partOfSpeech);
    } on SocketException {
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'No connection — try again when you are online',
      );
    } catch (e) {
      DebugLog.log('TRANSLATE', 'lookup failed for ${info.query}: $e');
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'Could not reach the translation service',
      );
    }
  }

  /// Drops an echo, strips markup and caps the list at five distinct senses.
  List<String> _clean(GoogleTranslation translation, String query) {
    final out = <String>[];
    final seen = <String>{};
    for (final candidate in [
      translation.primary,
      ...translation.alternatives,
    ]) {
      var t = candidate.trim().replaceAll(RegExp(r'<[^>]*>'), '').trim();
      if (t.isEmpty || t.length > 80) continue;
      if (t.toLowerCase() == query.trim().toLowerCase()) continue;
      if (t.toUpperCase().contains('GOOGLE')) continue;
      final key = t.toLowerCase();
      if (!seen.add(key)) continue;
      out.add(t);
      if (out.length >= 5) break;
    }
    return out;
  }

  bool _isEcho(String translated, String query) =>
      translated.trim().toLowerCase() == query.trim().toLowerCase();

  String _key(String word) => word.toLowerCase();

  bool _expired(_Cached entry) => _tsExpired(entry.createdAt);

  bool _tsExpired(int ts) =>
      DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts)) > ttl;

  LookupResult _build(
    TappedWord tapped,
    List<String> translations,
    String? partOfSpeech,
  ) {
    final pos = partOfSpeech?.trim();
    final entry = TermEntry(
      expression: tapped.word,
      reading: '',
      definitionTags: pos ?? '',
      rules: '',
      score: 0,
      glossary: [
        // A labelled first line so the POS reads as a caption, not a sense.
        if (pos != null && pos.isNotEmpty) TextGloss('$pos:'),
        for (final t in translations) TextGloss(t),
      ],
      sequence: 0,
      termTags: '',
      dictionary: 'Google',
    );
    return LookupResult(
      source: tapped.word,
      start: tapped.start,
      end: tapped.end,
      entries: [entry],
    );
  }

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
          if (value.partOfSpeech != null) 'pos': value.partOfSpeech,
        };
      });
      _allBuckets[langPair] = bucket;
      final notTargetRoot = <String, dynamic>{};
      _notTarget.forEach((target, words) {
        notTargetRoot[target] = Map<String, int>.from(words);
      });
      _allBuckets[kNotTargetCacheKey] = notTargetRoot;
      final tmp = File('${cacheFile.path}.tmp');
      await tmp.writeAsString(jsonEncode(_allBuckets), flush: true);
      await cacheFile.parent.create(recursive: true);
      await tmp.rename(cacheFile.path);
    } catch (e) {
      DebugLog.log('TRANSLATE-CACHE', 'could not save cache: $e');
    }
  }

  void dispose() {
    final client = _fetcher;
    if (client is HttpGoogleFetcher) client.dispose();
  }
}
