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
import 'boundary_oracle.dart';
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
    this.boundaryEngine,
    this.glossLangPair,
    this.maxEntries = 3000,
    this.ttl = const Duration(days: 30),
  }) : _fetcher = fetcher ?? HttpMyMemoryFetcher();

  /// e.g. `de|en` — target language first, native second.
  final String langPair;

  /// Optional lexicon-backed boundary oracle. For a no-space target (Japanese)
  /// a tap cannot be expanded over "word characters": a whole clause has none.
  /// The Yomitan engine maps the tap to the full headword, and supplies a base
  /// form plus an English gloss. Only set for pairs that ship NO dictionary —
  /// eng-jp already resolves both boundaries and meaning locally.
  final WordBoundaryOracle? boundaryEngine;

  /// When set, and the lexicon has an English gloss for the tapped word, ask
  /// MyMemory to translate the GLOSS into the native language instead of asking
  /// it to translate an isolated Japanese word. MyMemory's ja→ru is unreliable
  /// for particles and short words ("とても" → "и выполнять", "駅" → "Умая"),
  /// while en→ru on the dictionary gloss gives "очень" and "вокзал". Both are
  /// single API calls; the gloss is local.
  final String? glossLangPair;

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

  /// Everything the three resolve methods need about one tap. When a boundary
  /// engine is present, the "word" is the dictionary headword covering the tap
  /// and the popup spans exactly that headword — not a whole no-space clause.
  ({TappedWord tapped, String query, String pair, String key}) _tapInfo(
    String text,
    int tapIndex,
  ) {
    final engine = boundaryEngine;
    final fallback = tappedWord(text, tapIndex);
    if (engine == null || fallback == null) {
      final t = fallback ?? (word: '', start: tapIndex, end: tapIndex);
      return (tapped: t, query: t.word, pair: langPair, key: _key(t.word));
    }
    final r = engine.resolve(text, tapIndex);
    if (r == null) {
      // No Japanese headword covers this tap: native-language text and
      // punctuation are not lookup targets. Stay silent instead of asking the
      // API to translate a Russian word as if it were Japanese.
      return (
        tapped: (word: '', start: tapIndex, end: tapIndex),
        query: '',
        pair: langPair,
        key: '',
      );
    }
    final t = (word: r.source, start: r.start, end: r.end);
    final gloss = glossLangPair == null ? null : _englishGloss(r);
    if (gloss != null && gloss.isNotEmpty && gloss.length <= 80) {
      return (
        tapped: t,
        query: gloss,
        pair: glossLangPair!,
        key: '${glossLangPair!}:${_key(gloss)}',
      );
    }
    return (tapped: t, query: t.word, pair: langPair, key: _key(t.word));
  }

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
        final isOwn = name == langPair;
        final isGloss = glossLangPair != null && name == glossLangPair;
        if ((!isOwn && !isGloss) || value is! Map) return;
        value.forEach((word, entry) {
          if (entry is! Map) return;
          final list = entry['translations'];
          final ts = entry['ts'];
          if (list is List && ts is int) {
            // Gloss queries share one file with word queries; prefix their keys
            // so "to" cannot overwrite a tapped word with the same spelling.
            final key = isGloss
                ? '${glossLangPair}:${word.toString().toLowerCase()}'
                : word.toString();
            _cache[key] = _Cached(list.whereType<String>().toList(), ts);
          }
        });
      });
    } catch (e) {
      DebugLog.log('TRANSLATE-CACHE', 'could not read cache: $e');
    }
  }

  @override
  LookupResult? resolveSync(String text, int tapIndex) {
    final info = _tapInfo(text, tapIndex);
    if (info.tapped.word.isEmpty) return null;
    final hit = _cache[info.key];
    if (hit == null || _expired(hit) || hit.translations.isEmpty) return null;
    return _build(info.tapped, hit.translations);
  }

  @override
  bool isKnownMiss(String text, int tapIndex) {
    final info = _tapInfo(text, tapIndex);
    if (info.tapped.word.isEmpty) return false;
    final hit = _cache[info.key];
    if (hit != null && !_expired(hit) && hit.translations.isEmpty) return true;
    final targetMiss = _notTarget[_targetOf(info.pair)]?[info.key];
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
          : _build(tapped, cached.translations);
    }
    final targetMiss = _notTarget[_targetOf(info.pair)]?[key];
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
      final json = await _fetcher.fetch(info.query, info.pair);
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
      final translations = _parse(json, info.query);
      if (translations.isEmpty) {
        // Cache the miss: a repeat tap should stay silent, not open a card.
        final now = DateTime.now().millisecondsSinceEpoch;
        _cache[key] = _Cached(const [], now);
        // When the API only echoes the query, the word is not in the TARGET
        // language at all. Record that against the target code so switching
        // native language (de|en -> de|ru) keeps the miss, while switching
        // target (de|en -> en|de) makes the word lookable again.
        if (_isEcho(json, info.query)) {
          _notTarget.putIfAbsent(_targetOf(info.pair), () => {})[key] = now;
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

  /// The first clean English gloss from a Jitendex entry. Structured glosses
  /// flatten to "part of speech\nactual gloss\n...\nexample sentence", so taking
  /// `glossTexts.first` sends words like "noun" or a full example to the API —
  /// neither is a translation of the tapped word. Filter those out.
  String? _englishGloss(LookupResult r) {
    const noise = {
      'noun',
      'verb',
      'adjective',
      'adverb',
      'particle',
      'interjection',
      'aux-verb',
      'auxiliary',
      'copula',
      'suffix',
      'prefix',
      'exp',
      'unclass',
      'conjunction',
      'pronoun',
      'counter',
      'expression',
    };
    final japanese = RegExp(r'[\u3040-\u30ff\u4e00-\u9fff]');
    for (final g in r.primary.glossTexts) {
      for (final line in g.split(RegExp(r'[\r\n]+'))) {
        final t = line.trim();
        if (t.isEmpty || t.length > 42 || japanese.hasMatch(t)) continue;
        final lower = t.toLowerCase();
        if (noise.contains(lower)) continue;
        // Jitendex often flattens a run of part-of-speech tags into one
        // concatenated token ("adjectivalkana", "copulaaux-verbpolite"). Those
        // are metadata, not a gloss.
        if (!t.contains(' ') &&
            RegExp(
              r'noun|verb|adj|adv|particle|interjection|copula|aux|dan|'
              r'kana|exp|suffix|prefix|abbr|unclass|polite',
            ).hasMatch(lower)) {
          continue;
        }
        if (lower == 'polite') continue;
        if (lower.startsWith('5-dan') ||
            lower.startsWith('1-dan') ||
            (lower.contains('intransitive') || lower.contains('transitive'))) {
          continue;
        }
        if (lower.startsWith('note') ||
            lower.startsWith('see ') ||
            lower.startsWith('forms') ||
            lower.startsWith('jmdict') ||
            lower.startsWith('tatoeba')) {
          continue;
        }
        // A long sentence ending in a stop is an example, not a gloss.
        if (t.endsWith('.') && t.length > 22 && t.contains(' ')) continue;
        return t;
      }
    }
    return null;
  }

  String _key(String word) => word.toLowerCase();

  String _targetOf(String pair) => pair.split('|').first;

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
      final glossPrefix = glossLangPair == null ? null : '$glossLangPair:';
      _cache.forEach((key, value) {
        if (glossPrefix != null && key.startsWith(glossPrefix)) return;
        bucket[key] = {
          'translations': value.translations,
          'ts': value.createdAt,
        };
      });
      // Merge into the full file: writing only the active pair would erase the
      // caches of every other language pair on each pair switch. The gloss
      // queries live in their own bucket so they never collide with word keys.
      _allBuckets[langPair] = bucket;
      if (glossLangPair != null) {
        final glossBucket = <String, dynamic>{};
        final prefix = '$glossLangPair:';
        _cache.forEach((key, value) {
          if (!key.startsWith(prefix)) return;
          glossBucket[key.substring(prefix.length)] = {
            'translations': value.translations,
            'ts': value.createdAt,
          };
        });
        _allBuckets[glossLangPair!] = glossBucket;
      }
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
