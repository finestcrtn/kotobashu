// Google Translate's public web endpoint, used as the translation backend for
// pairs that ship no Yomitan dictionary.
//
// One GET per distinct word, a reused keep-alive HttpClient, and a strict
// parser for the mixed-type JSON array Google returns. No API key is involved;
// the endpoint is the same one the Translate web UI calls.
library;

import 'dart:convert';
import 'dart:io';

/// Our ISO 639-1 codes; Google uses the same codes for every language this app
/// supports. The map exists so a future exception is a one-line change rather
/// than a silent mistranslation for every pair. (Google's Chinese is `zh-CN`,
/// but Chinese is not one of our 31 languages.)
const Map<String, String> kGoogleLanguageCodes = {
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

String googleLanguageCode(String code) => kGoogleLanguageCodes[code] ?? code;

/// What one successful translation looks like to the resolver.
class GoogleTranslation {
  const GoogleTranslation({
    required this.primary,
    this.alternatives = const [],
    this.partOfSpeech,
  });

  /// The translated sentence/word from `dt=t`.
  final String primary;

  /// Extra senses from `dt=bd` when Google supplies them (often for Latin
  /// pairs; absent for Japanese). Never includes the primary.
  final List<String> alternatives;

  /// Part of speech from the first `dt=bd` sense, e.g. `noun`, `article`.
  final String? partOfSpeech;
}

abstract class GoogleFetcher {
  Future<GoogleTranslation> fetch(String text, String langPair);
}

class HttpGoogleFetcher implements GoogleFetcher {
  HttpGoogleFetcher({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;

  @override
  Future<GoogleTranslation> fetch(String text, String langPair) async {
    final pair = langPair.split('|');
    if (pair.length != 2) {
      throw FormatException('bad translation pair "$langPair"');
    }
    final sl = googleLanguageCode(pair.first);
    final tl = googleLanguageCode(pair.last);

    // Primary: the web endpoint Google's own Translate UI calls. It carries
    // dictionary senses (dt=bd) as well as the translation, so it gives the
    // richest result when it is reachable.
    Object? primaryError;
    try {
      final uri = Uri.https('translate.googleapis.com', '/translate_a/single')
          .replace(
            query:
                'client=gtx'
                '&sl=${Uri.encodeQueryComponent(sl)}'
                '&tl=${Uri.encodeQueryComponent(tl)}'
                '&dt=t'
                '&dt=bd'
                '&q=${Uri.encodeQueryComponent(text)}',
          );
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.headers.set('User-Agent', 'kotoba/1.0');
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode == 200) {
        return parseGoogleTranslation(jsonDecode(body));
      }
      primaryError =
          HttpException('Google Translate returned ${response.statusCode}');
    } catch (e) {
      primaryError = e;
    }

    // Still Google — the endpoint Chrome's built-in translation uses. Some
    // networks (shared/VPN exits) get HTTP 429 "automated queries" from the
    // primary host while this Google host answers normally. It returns the
    // translation only, with no dictionary senses.
    try {
      final uri = Uri.https('clients5.google.com', '/translate_a/t', {
        'client': 'dict-chrome-ex',
        'sl': sl,
        'tl': tl,
        'q': text,
      });
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.headers.set('User-Agent', 'kotoba/1.0');
      final response =
          await request.close().timeout(const Duration(seconds: 12));
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode == 200) {
        return parseChromeTranslation(jsonDecode(body));
      }
      throw HttpException('Google returned ${response.statusCode}');
    } catch (e) {
      throw HttpException('Google translation unavailable: $e '
          '(primary endpoint: $primaryError)');
    }
  }

  void dispose() => _client.close();
}

/// Parses the flat `["translation", ...]` array returned by the Chrome
/// translation endpoint into the same shape the lookup resolver expects.
GoogleTranslation parseChromeTranslation(Object? decoded) {
  if (decoded is! List) {
    throw const FormatException('not a Google translation response');
  }
  final values = decoded
      .whereType<String>()
      .map((s) => _decodeEntities(s).trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (values.isEmpty) {
    throw const FormatException('Google returned no translation');
  }
  return GoogleTranslation(
    primary: values.first,
    alternatives: values.skip(1).toList(),
  );
}

/// Parses Google's mixed-type array. `d[0]` is a list of segments, each
/// `[translated, original, ...]`; `d[1]` (when present) is a list of dictionary
/// senses `[partOfSpeech, [translations], ...]`.
GoogleTranslation parseGoogleTranslation(Object? decoded) {
  if (decoded is! List || decoded.isEmpty) {
    throw const FormatException('not a Google translation response');
  }
  final segments = decoded.first;
  final buffer = StringBuffer();
  if (segments is List) {
    for (final seg in segments) {
      if (seg is List && seg.isNotEmpty && seg.first is String) {
        buffer.write(seg.first as String);
      }
    }
  }
  final primary = _decodeEntities(buffer.toString()).trim();
  if (primary.isEmpty) {
    throw const FormatException('Google returned no translation');
  }

  final alternatives = <String>[];
  String? partOfSpeech;
  if (decoded.length > 1 && decoded[1] is List) {
    final senses = decoded[1] as List;
    final first = senses.isNotEmpty ? senses.first : null;
    if (first is List && first.isNotEmpty && first.first is String) {
      partOfSpeech = (first.first as String).trim().isEmpty
          ? null
          : (first.first as String).trim();
    }
    for (final sense in senses) {
      if (sense is! List || sense.length < 2 || sense[1] is! List) continue;
      for (final value in sense[1] as List) {
        if (value is! String) continue;
        final t = _decodeEntities(value).trim();
        if (t.isEmpty || t.toLowerCase() == primary.toLowerCase()) continue;
        if (alternatives.any((a) => a.toLowerCase() == t.toLowerCase())) {
          continue;
        }
        alternatives.add(t);
        if (alternatives.length >= 4) break;
      }
      if (alternatives.length >= 4) break;
    }
  }
  return GoogleTranslation(
    primary: primary,
    alternatives: alternatives,
    partOfSpeech: partOfSpeech,
  );
}

String _decodeEntities(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ');
