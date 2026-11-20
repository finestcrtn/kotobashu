// Translation-API lookup backend.
//
// Used only by pairs that ship no dictionary (en-de, and custom pairs). The
// local Yomitan path and every existing pair are untouched. A tap opens a card
// immediately; the answer (or a small "no definition" / offline message) fills
// it in when the request finishes, and both positive and negative answers are
// cached on device so the next tap is instant and works offline.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/debug/debug_log.dart';
import 'dictionary_data.dart';
import 'lookup_engine.dart';
import 'lookup_text.dart';
import 'word_resolver.dart';

/// Our codes are ISO 639-1; MyMemory uses the same codes. The map exists so a
/// future exception (a language MyMemory names differently) is a one-line
/// change instead of a silent mistranslation for every pair.
const Map<String, String> kMyMemoryLanguageCodes = {
  'ar': 'ar',
  'bg': 'bg',
  'cs': 'cs',
  'da': 'da',
  'de': 'de',
  'el': 'el',
  'en': 'en',
  'es': 'es',
  'et': 'et',
  'fi': 'fi',
  'fr': 'fr',
  'hi': 'hi',
  'hr': 'hr',
  'hu': 'hu',
  'id': 'id',
  'it': 'it',
  'ja': 'ja',
  'ko': 'ko',
  'lt': 'lt',
  'lv': 'lv',
  'nl': 'nl',
  'pl': 'pl',
  'pt': 'pt',
  'ro': 'ro',
  'ru': 'ru',
  'sk': 'sk',
  'sl': 'sl',
  'sv': 'sv',
  'tr': 'tr',
  'uk': 'uk',
  'vi': 'vi',
};

String myMemoryLanguageCode(String code) =>
    kMyMemoryLanguageCodes[code] ?? code;

/// Minimal seam so tests never touch the network.
abstract class MyMemoryFetcher {
  Future<Map<String, dynamic>> fetch(String word, String langPair);
}

/// The real client. One HttpClient is kept for the whole session: reusing its
/// idle keep-alive connections avoids a fresh DNS + TLS handshake per tap.
class HttpMyMemoryFetcher implements MyMemoryFetcher {
  HttpMyMemoryFetcher({HttpClient? client}) : _injected = client;

  final HttpClient? _injected;
  HttpClient? _own;

  HttpClient get _client =>
      _injected ??
      (_own ??= HttpClient()
        ..userAgent = 'kotoba/1.0'
        ..connectionTimeout = const Duration(seconds: 6)
        ..idleTimeout = const Duration(seconds: 60)
        ..maxConnectionsPerHost = 4);

  @override
  Future<Map<String, dynamic>> fetch(String word, String langPair) async {
    final uri = Uri.https('api.mymemory.translated.net', '/get', {
      'q': word,
      'langpair': langPair,
    });
    final request = await _client
        .getUrl(uri)
        .timeout(const Duration(seconds: 6));
    final response = await request.close().timeout(const Duration(seconds: 12));
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw HttpException('MyMemory returned ${response.statusCode}');
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('MyMemory response is not an object');
    }
    return decoded;
  }

  void dispose() {
    _own?.close();
    _own = null;
  }
}

/// Reserved key in the shared cache file for target-language-scoped misses.
const String kNotTargetCacheKey = '@notTarget';

class _Cached {
  const _Cached(this.translations, this.createdAt);
  // An empty list is a cached "no definition", not a corrupt entry.
  final List<String> translations;
  final int createdAt;
}

class MyMemoryResolver implements WordResolver {
  MyMemoryResolver({
    required this.langPair,
    required this.languageName,
    required this.cacheFile,
    MyMemoryFetcher? fetcher,
    this.maxEntries = 3000,
    this.ttl = const Duration(days: 30),
  }) : _fetcher = fetcher ?? HttpMyMemoryFetcher();

  /// e.g. `de|en` — target language first, native second.
  final String langPair;

  /// Human name of the target language, for the "No definition for X" card.
  final String languageName;
  final File cacheFile;
  final MyMemoryFetcher _fetcher;
  final int maxEntries;
  final Duration ttl;

  final Map<String, _Cached> _cache = {};

  /// Every pair's bucket from the cache file. Saving must preserve the others:
  /// writing only the active pair used to erase caches on pair switch.
  final Map<String, dynamic> _allBuckets = {};

  /// "This word is not in the TARGET language" is a fact about the target, not
  /// about the native language. Keyed by target code so a miss while target=de
  /// also applies to de|ru / de|ja, but never to a different target.
  final Map<String, Map<String, int>> _notTarget = {};

  bool _loaded = false;
  bool _quotaFinished = false;

  String get targetCode => langPair.split('|').first;

  @override
  bool get showsLoadingCard => true;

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
        // Keep other pairs' buckets intact when we later save.
        _allBuckets[name] = value;
        if (name != langPair || value is! Map) return;
        value.forEach((word, entry) {
          if (entry is! Map) return;
          final list = entry['translations'];
          final ts = entry['ts'];
          if (list is List && ts is int) {
            _cache[word.toString()] = _Cached(
              list.whereType<String>().toList(),
              ts,
            );
          }
        });
      });
    } catch (e) {
      DebugLog.log('TRANSLATE-CACHE', 'could not read cache: $e');
    }
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) {
    final tapped = tappedWord(text, tapIndex);
    if (tapped == null) return null;
    final hit = _cache[_key(tapped.word)];
    if (hit == null || _expired(hit) || hit.translations.isEmpty) return null;
    return _build(tapped, hit.translations);
  }

  @override
  bool isKnownMiss(String text, int tapIndex) {
    final tapped = tappedWord(text, tapIndex);
    if (tapped == null) return false;
    final key = _key(tapped.word);
    final hit = _cache[key];
    if (hit != null && !_expired(hit) && hit.translations.isEmpty) return true;
    final targetMiss = _notTarget[targetCode]?[key];
    return targetMiss != null && !_tsExpired(targetMiss);
  }

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async {
    final tapped = tappedWord(text, tapIndex);
    if (tapped == null) return null;
    final key = _key(tapped.word);
    final cached = _cache[key];
    if (cached != null && !_expired(cached)) {
      return cached.translations.isEmpty
          ? LookupResult.noDefinition(
              tapped.word,
              tapped.start,
              tapped.end,
              languageName,
            )
          : _build(tapped, cached.translations);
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
    if (_quotaFinished) {
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'Translation quota reached — try again later',
      );
    }

    try {
      final json = await _fetcher.fetch(tapped.word, langPair);
      if (json['quotaFinished'] == true) {
        _quotaFinished = true;
        DebugLog.log('TRANSLATE', 'MyMemory daily quota finished');
        return LookupResult.lookupError(
          tapped.word,
          tapped.start,
          tapped.end,
          'Translation quota reached — try again later',
        );
      }
      if (json['responseStatus'] != 200) {
        return LookupResult.lookupError(
          tapped.word,
          tapped.start,
          tapped.end,
          'Translation service unavailable',
        );
      }
      final translations = _parse(json, tapped.word);
      if (translations.isEmpty) {
        // Cache the miss: a repeat tap should stay silent, not open a card.
        final now = DateTime.now().millisecondsSinceEpoch;
        _cache[key] = _Cached(const [], now);
        // When the API only echoes the query, the word is not in the TARGET
        // language at all. Record that against the target code so switching
        // native language (de|en -> de|ru) keeps the miss, while switching
        // target (de|en -> en|de) makes the word lookable again.
        if (_isEcho(json, tapped.word)) {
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
      );
      _prune();
      await _saveCache();
      return _build(tapped, translations);
    } on SocketException {
      // Offline is transient: no card is cached, so a later tap retries.
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'No connection — try again when you are online',
      );
    } catch (e) {
      DebugLog.log('TRANSLATE', 'lookup failed for ${tapped.word}: $e');
      return LookupResult.lookupError(
        tapped.word,
        tapped.start,
        tapped.end,
        'Could not reach the translation service',
      );
    }
  }

  String _key(String word) => word.toLowerCase();

  bool _expired(_Cached entry) => _tsExpired(entry.createdAt);

  bool _tsExpired(int ts) =>
      DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts)) > ttl;

  /// MyMemory echoes the query when the word is not in the source language.
  /// That is the signal for a target-scoped "not in this language" miss.
  bool _isEcho(Map<String, dynamic> json, String word) {
    final data = json['responseData'];
    final translated = data is Map ? data['translatedText'] : null;
    return translated is String &&
        translated.trim().toLowerCase() == word.toLowerCase();
  }

  LookupResult _build(TappedWord tapped, List<String> translations) {
    final entry = TermEntry(
      expression: tapped.word,
      reading: '',
      definitionTags: '',
      rules: '',
      score: 0,
      glossary: [for (final t in translations) TextGloss(t)],
      sequence: 0,
      termTags: '',
      dictionary: 'MyMemory',
    );
    return LookupResult(
      source: tapped.word,
      start: tapped.start,
      end: tapped.end,
      entries: [entry],
    );
  }

  /// Best translation first, then distinct alternatives from `matches`.
  ///
  /// A response that only echoes the query ("strawberry" for de|en) is how the
  /// API says it has nothing useful: after filtering it is empty, so the card
  /// becomes a "no definition" message instead of bogus translations.
  List<String> _parse(Map<String, dynamic> json, String word) {
    final out = <String>[];
    final seen = <String>{};
    void add(Object? value) {
      if (value is! String) return;
      var t = value.trim();
      t = t.replaceAll(RegExp(r'<[^>]*>'), '').trim();
      if (t.isEmpty || t.length > 80) return;
      if (t.toUpperCase().contains('MYMEMORY')) return;
      if (t.toLowerCase() == word.toLowerCase()) return;
      final key = t.toLowerCase();
      if (seen.contains(key)) return;
      seen.add(key);
      out.add(t);
    }

    final data = json['responseData'];
    if (data is Map) add(data['translatedText']);
    final matches = json['matches'];
    if (matches is List) {
      for (final m in matches) {
        if (m is! Map) continue;
        // MyMemory mixes curated translations (quality 70-74) with public
        // corpus fragments (quality 0). The low-quality rows are how a word
        // that is not in the target language still produces matches, so they
        // must not reach the card.
        final quality = int.tryParse(m['quality']?.toString() ?? '') ?? 0;
        if (quality < 50) continue;
        add(m['translation']);
        if (out.length >= 5) break;
      }
    }
    return out.take(5).toList();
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
        };
      });
      // Merge into the full file: writing only the active pair would erase the
      // caches of every other language pair on each pair switch.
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
    if (client is HttpMyMemoryFetcher) client.dispose();
  }
}
