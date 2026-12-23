// TextTutor web-page import. Turns a URL into the main readable article text —
// what browser Reader Mode shows — and feeds it into the ordinary TextTutor
// new-session path. No custom browser: the primary path reads a real web view's
// DOM with Mozilla Readability; the pure-Dart path is the fallback for static
// pages and for platforms without a stable WebView.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;
import 'package:html_readability/html_readability.dart';
import 'package:http/http.dart' as http;

import 'text_tutor_http_client.dart';

enum TextTutorWebImportFailure { badUrl, fetchFailed, blocked, noContent }

class TextTutorWebImportException implements Exception {
  const TextTutorWebImportException(this.kind, [this.detail = '']);

  final TextTutorWebImportFailure kind;
  final String detail;

  String get message => switch (kind) {
    TextTutorWebImportFailure.badUrl =>
      'Enter a full http:// or https:// web address.',
    TextTutorWebImportFailure.fetchFailed =>
      'The page could not be loaded. Check the address and your connection.',
    TextTutorWebImportFailure.blocked =>
      'This site refused the request. Try another page.',
    TextTutorWebImportFailure.noContent =>
      'No readable article text was found on this page.',
  };

  @override
  String toString() =>
      'TextTutorWebImportException($kind): $message ${detail.isEmpty ? '' : '— $detail'}';
}

class TextTutorWebImportResult {
  const TextTutorWebImportResult({
    required this.text,
    required this.title,
    required this.url,
  });

  final String text;
  final String title;
  final String url;
}

class TextTutorWebImport {
  TextTutorWebImport._();

  /// Short Japanese articles are common; the Readability default (500) is
  /// English-tuned and rejects them.
  static const int minChars = 120;

  static const ReadabilityOptions _options = ReadabilityOptions(
    charThreshold: 150,
    // Stricter cleanup: drop "related reading" blurbs with many links.
    linkDensityModifier: -0.1,
  );

  static Uri parseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty || !value.contains('://')) value = 'https://$value';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const TextTutorWebImportException(TextTutorWebImportFailure.badUrl);
    }
    return uri;
  }

  /// Pure function used by tests and by both extraction paths. [targetLanguage]
  /// gates language-specific cleanup rules (e.g. Japanese furigana / chrome)
  /// so every language pair uses the same generic reader mode.
  static TextTutorWebImportResult fromHtml(
    String source,
    Uri url, {
    String targetLanguage = 'en',
  }) {
    final japanese = _isJapanese(targetLanguage);
    // Satori Reader renders its article from an embedded JSON model, so a
    // JS-less fetch sees only UI chrome. Read that model directly when present.
    if (url.host.endsWith('satorireader.com') ||
        source.contains('satorireader.com')) {
      final satoriText = _extractSatori(source);
      if (satoriText != null && satoriText.length >= minChars) {
        final title =
            RegExp(
              r'<title[^>]*>([^<]*)</title>',
              caseSensitive: false,
            ).firstMatch(source)?.group(1)?.trim() ??
            '';
        return TextTutorWebImportResult(
          text: cleanup(satoriText, targetLanguage: targetLanguage),
          title: title,
          url: url.toString(),
        );
      }
    }
    final prepared = _prepareHtml(source, japanese: japanese);
    final article = readability(
      prepared,
      documentUri: url,
      options: _options,
      fallbackTitle: url.host,
    );
    // Readability's cleaned article HTML keeps paragraph elements, so our
    // block-aware DOM walk preserves real line breaks (and strips everything
    // else). Fall back to its raw textContent if HTML is unavailable.
    final articleHtml = article.htmlContent.trim();
    final text = cleanup(
      articleHtml.isEmpty
          ? article.textContent
          : articleHtmlToText(articleHtml),
      targetLanguage: targetLanguage,
    );
    if (text.length < minChars) {
      throw const TextTutorWebImportException(
        TextTutorWebImportFailure.noContent,
      );
    }
    return TextTutorWebImportResult(
      text: text,
      title: article.title,
      url: url.toString(),
    );
  }

  /// Block-aware HTML→text used on Readability's cleaned article HTML.
  static String articleHtmlToText(String html) {
    final document = parser.parse(html);
    final buffer = StringBuffer();

    void walk(dom.Node node) {
      if (node is dom.Text) {
        buffer.write(node.text.replaceAll(RegExp(r'<[^<>]*>'), ''));
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName ?? '';
      if (const {
        'head',
        'link',
        'meta',
        'style',
        'script',
        'noscript',
        'iframe',
        'object',
      }.contains(tag)) {
        return;
      }
      final block = const {
        'p',
        'div',
        'section',
        'article',
        'blockquote',
        'pre',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'li',
        'ul',
        'ol',
        'tr',
        'table',
        'br',
        'hr',
      }.contains(tag);
      if (block) buffer.write('\n');
      for (final child in node.nodes) {
        walk(child);
      }
      if (block) buffer.write('\n');
    }

    final root = document.body ?? document.documentElement;
    if (root == null) return '';
    for (final node in root.nodes) {
      walk(node);
    }
    return buffer.toString();
  }

  /// Satori Reader's `var content = {...}` article model: paragraphs → sentences
  /// → runs → (nested) parts with `text`. Returns null when not found.
  static String? _extractSatori(String source) {
    const marker = 'var content = ';
    final idx = source.indexOf(marker);
    if (idx < 0) return null;
    final start = idx + marker.length;
    final end = _jsonObjectEnd(source, start);
    if (end == null) return null;
    try {
      final decoded = jsonDecode(source.substring(start, end));
      if (decoded is! Map) return null;
      final paragraphs = decoded['paragraphs'];
      if (paragraphs is! List) return null;
      final lines = <String>[];
      for (final paragraph in paragraphs) {
        if (paragraph is! Map) continue;
        final sentences = paragraph['sentences'];
        if (sentences is! List) continue;
        final buffer = StringBuffer();
        for (final sentence in sentences) {
          if (sentence is! Map) continue;
          final runs = sentence['runs'];
          if (runs is! List) continue;
          for (final run in runs) {
            if (run is! Map) continue;
            final parts = run['parts'];
            if (parts is List) _collectSatoriParts(parts, buffer);
          }
        }
        final line = buffer.toString().trim();
        if (line.isNotEmpty) lines.add(line);
      }
      return lines.isEmpty ? null : lines.join('\n');
    } catch (_) {
      return null;
    }
  }

  static void _collectSatoriParts(List<Object?> parts, StringBuffer buffer) {
    for (final part in parts) {
      if (part is! Map) continue;
      final text = part['text'];
      if (text is String) buffer.write(text);
      final children = part['parts'];
      if (children is List) _collectSatoriParts(children, buffer);
    }
  }

  static int? _jsonObjectEnd(String source, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < source.length; i++) {
      final c = source.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == 0x5C) {
          escaped = true;
        } else if (c == 0x22) {
          inString = false;
        }
        continue;
      }
      if (c == 0x22) {
        inString = true;
      } else if (c == 0x7B) {
        depth++;
      } else if (c == 0x7D) {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    return null;
  }

  /// Fetch raw HTML and extract the article. Used on Linux (no stable WebView)
  /// and as the fallback when the in-page extraction finds too little text.
  static Future<TextTutorWebImportResult> fetch(
    Uri url, {
    String targetLanguage = 'en',
  }) async {
    http.Response response;
    final client = TextTutorHttpClient.create();
    try {
      response = await client
          .get(
            url,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/126.0 Safari/537.36',
              'Accept-Language': 'ja,en;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 25));
    } on http.ClientException catch (e) {
      throw TextTutorWebImportException(
        TextTutorWebImportFailure.fetchFailed,
        e.message,
      );
    } catch (e) {
      throw TextTutorWebImportException(
        TextTutorWebImportFailure.fetchFailed,
        e.toString(),
      );
    } finally {
      client.close();
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const TextTutorWebImportException(
        TextTutorWebImportFailure.blocked,
      );
    }
    if (response.statusCode >= 400) {
      throw TextTutorWebImportException(
        TextTutorWebImportFailure.fetchFailed,
        'HTTP ${response.statusCode}',
      );
    }
    return fromHtml(
      _decodeBody(response.bodyBytes),
      url,
      targetLanguage: targetLanguage,
    );
  }

  static bool _isJapanese(String languageCode) =>
      languageCode.toLowerCase().startsWith('ja');

  /// Pre-clean markup that would otherwise leak into the study text: scripts,
  /// styles, embeds, and (for Japanese only) furigana readings. Readability
  /// handles nav/ads/widgets generically for every language.
  static String _prepareHtml(String source, {required bool japanese}) {
    final document = parser.parse(source);
    final selector = japanese
        ? 'rt, rp, script, style, noscript, iframe, object, svg'
        : 'script, style, noscript, iframe, object, svg';
    for (final node in document.querySelectorAll(selector)) {
      node.remove();
    }
    return document.outerHtml;
  }

  /// Strip tag-like remnants, decode entities and drop obvious UI chrome lines.
  static String cleanup(String raw, {String targetLanguage = 'en'}) {
    final japanese = _isJapanese(targetLanguage);
    // Decode first: escaped markup (`&lt;span&gt;`) must be stripped as a tag
    // too, otherwise it reaches the study text as a literal "<span>".
    var text = raw
        .replaceAll(RegExp(r'&nbsp;|&#160;|&#xA0;'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    text = text.replaceAll(RegExp(r'<[^<>]*>'), '');
    return text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .where((line) => line.isNotEmpty && !_isChrome(line, japanese))
        .join('\n')
        .trim();
  }

  /// Language-neutral UI chrome words (work for any page language).
  static const List<String> _genericChrome = [
    'Cookie',
    'Share this',
    'Subscribe',
    'All rights reserved',
  ];

  /// Japanese-only chrome cues, applied only when Japanese is the target.
  static const List<String> _japaneseChrome = [
    '関連記事',
    'もっと見る',
    'おすすめ記事',
    'この記事をシェア',
    '記事をシェア',
    '広告',
    'プライバシー',
    '会員登録',
    'ニュースレター',
  ];

  static bool _isChrome(String line, bool japanese) {
    if (line.length < 90 && _genericChrome.any((word) => line.contains(word))) {
      return true;
    }
    if (japanese &&
        line.length < 90 &&
        _japaneseChrome.any((word) => line.contains(word))) {
      return true;
    }
    // Breadcrumb trails ("Site > Section > Story") are chrome in any language.
    if (line.length < 120 && ' > '.allMatches(line).length >= 2) return true;
    // Wikipedia's Japanese source footnote.
    if (japanese && line.startsWith('出典:')) return true;
    return false;
  }

  static String _decodeBody(Uint8List bytes) {
    final head = latin1.decode(bytes.sublist(0, math.min(bytes.length, 2048)));
    final match = RegExp(
      "charset\\s*=\\s*[\"']?([A-Za-z0-9_-]+)",
      caseSensitive: false,
    ).firstMatch(head);
    final charset = match?.group(1)?.toLowerCase() ?? '';
    if (charset.contains('shift') ||
        charset == 'sjis' ||
        charset == 'cp932' ||
        charset == 'windows-31j') {
      return ShiftJISDecoder().convert(bytes);
    }
    if (charset.contains('euc-jp')) return EucJPDecoder().convert(bytes);
    return utf8.decode(bytes, allowMalformed: true);
  }
}
