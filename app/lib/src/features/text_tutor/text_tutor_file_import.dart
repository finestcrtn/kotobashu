// TextTutor file imports. Everything here produces one thing: plain text that
// is fed into the exact same "new session" path as pasted text. No separate
// lesson engine and no new prompts — the imported text is ordinary TextTutor
// text, with only the file name kept as a label.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:file_picker/file_picker.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' show parse;
import 'package:path/path.dart' as p;
import 'package:unseal/unseal.dart';

/// Why an import could not produce text. These are shown to the user as short,
/// plain messages; they never carry a stack trace.
enum TextTutorImportFailure {
  unsupportedFormat,
  drmProtected,
  encrypted,
  noTextLayer,
  corrupt,
  emptyDocument,
  tooLarge,
}

class TextTutorImportException implements Exception {
  const TextTutorImportException(this.kind, [this.detail = '']);

  final TextTutorImportFailure kind;
  final String detail;

  String get message => switch (kind) {
    TextTutorImportFailure.unsupportedFormat =>
      'This file format is not supported. Use txt, epub, fb2, pdf, docx, '
          'rtf, mobi or html.',
    TextTutorImportFailure.drmProtected =>
      'This file is protected by DRM, so its text cannot be imported.',
    TextTutorImportFailure.encrypted =>
      'This file is encrypted. Remove the password protection and try again.',
    TextTutorImportFailure.noTextLayer =>
      'This PDF has no text layer (it is a scanned image). '
          'OCR is not supported.',
    TextTutorImportFailure.corrupt => 'This file could not be read. It may be damaged or not what its name says.',
    TextTutorImportFailure.emptyDocument => 'No text was found in this file.',
    TextTutorImportFailure.tooLarge => 'This file is too large to import.',
  };

  @override
  String toString() =>
      'TextTutorImportException($kind): ${message}'
      '${detail.isEmpty ? '' : ' — $detail'}';
}

class TextTutorImportResult {
  const TextTutorImportResult({required this.text, required this.name});

  final String text;

  /// File name shown in the session as a quiet source label.
  final String name;
}

/// Test seam: the page can inject a canned picker during widget tests.
typedef TextTutorImportPicker = Future<TextTutorImportResult?> Function();

class TextTutorFileImport {
  TextTutorFileImport._();

  /// Guard against picking a huge archive and running out of memory.
  static const int maxBytes = 50 * 1024 * 1024;

  /// Extensions offered in the OS file explorer. Everything else is refused
  /// with [TextTutorImportFailure.unsupportedFormat].
  static const List<String> allowedExtensions = [
    'txt',
    'text',
    'md',
    'markdown',
    'mdown',
    'epub',
    'fb2',
    'fbz',
    'pdf',
    'docx',
    'odt',
    'rtf',
    'mobi',
    'azw3',
    'azw',
    'prc',
    'pdb',
    'txtz',
    'htmlz',
    'html',
    'htm',
    'xhtml',
    'djvu',
    'zip', // .fb2.zip / .txt.zip are detected from their bytes by unseal.
  ];

  /// Opens the OS-native explorer, reads the picked file and returns its text.
  /// `null` means the user cancelled.
  static Future<TextTutorImportResult?> pick() async {
    // Android's SAF picker filters by MIME type, not extension: unknown types
    // like .fb2 have no MIME mapping and many providers report .epub as
    // application/octet-stream, so both appear greyed-out/unselectable with a
    // custom filter. Show every file there and validate after picking; desktop
    // pickers filter by extension correctly and stay filtered.
    final files = Platform.isAndroid
        ? await FilePicker.pickFiles(type: FileType.any)
        : await FilePicker.pickFiles(
            type: FileType.custom,
            allowedExtensions: allowedExtensions,
          );
    if (files.isEmpty) return null;
    final file = files.first;
    // readAsBytes() works for both a file path and an Android content:// URI.
    return read(bytes: await file.readAsBytes(), name: file.name);
  }

  /// Converts file bytes to clean, line-preserving text. Pure enough for unit
  /// tests: no platform channel, no UI.
  static Future<TextTutorImportResult> read({
    required Uint8List bytes,
    required String name,
  }) async {
    if (bytes.isEmpty) {
      throw const TextTutorImportException(
        TextTutorImportFailure.emptyDocument,
      );
    }
    if (bytes.length > maxBytes) {
      throw const TextTutorImportException(TextTutorImportFailure.tooLarge);
    }
    final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
    if (ext.isEmpty) return _readWithoutExtension(bytes, name);
    if (!allowedExtensions.contains(ext)) {
      throw const TextTutorImportException(
        TextTutorImportFailure.unsupportedFormat,
      );
    }

    // Plain text is decoded here, not by unseal: unseal's detector does not
    // cover Shift_JIS / EUC-JP, which are common for Japanese text files.
    if (ext == 'txt' || ext == 'text') {
      return TextTutorImportResult(
        text: normalise(_decodePlainText(bytes)),
        name: name,
      );
    }
    // unseal preserves HTML source verbatim; our DOM walk turns tags into
    // paragraph/line breaks instead of showing them as text.
    if (ext == 'html' || ext == 'htm' || ext == 'xhtml') {
      return TextTutorImportResult(
        text: normalise(htmlToText(_decodePlainText(bytes))),
        name: name,
      );
    }
    final md = ext == 'md' || ext == 'markdown' || ext == 'mdown';
    return _readBook(bytes, name, markdown: md);
  }

  /// Android document providers sometimes return a display name with no
  /// extension (especially for cloud/Files-provider documents). Sniff the
  /// content from its bytes instead of rejecting a perfectly good book.
  static Future<TextTutorImportResult> _readWithoutExtension(
    Uint8List bytes,
    String name,
  ) async {
    try {
      final book = await Unseal.read(bytes);
      if (book.format == BookFormat.txt) {
        return TextTutorImportResult(
          text: normalise(_decodePlainText(bytes)),
          name: name,
        );
      }
      return _resultFromBook(book, name);
    } on DrmProtectedException {
      throw const TextTutorImportException(TextTutorImportFailure.drmProtected);
    } on PdfEncryptedException {
      throw const TextTutorImportException(TextTutorImportFailure.encrypted);
    } on TextTutorImportException {
      rethrow;
    } catch (_) {
      // Not a recognised book format: try plain text (UTF-8 / Shift_JIS).
      try {
        final text = normalise(_decodePlainText(bytes));
        if (_looksLikeText(text)) {
          return TextTutorImportResult(text: text, name: name);
        }
      } catch (_) {}
      throw const TextTutorImportException(
        TextTutorImportFailure.unsupportedFormat,
      );
    }
  }

  static Future<TextTutorImportResult> _readBook(
    Uint8List bytes,
    String name, {
    required bool markdown,
  }) async {
    try {
      // Markdown needs the file name to be recognised as standalone Markdown;
      // every other format is detected from its bytes (magic/signature).
      final Book book = markdown
          ? parseMarkdownBook(bytes, sourceName: name)
          : await Unseal.read(bytes);
      return _resultFromBook(book, name);
    } on TextTutorImportException {
      rethrow;
    } on DrmProtectedException {
      throw const TextTutorImportException(TextTutorImportFailure.drmProtected);
    } on PdfEncryptedException {
      throw const TextTutorImportException(TextTutorImportFailure.encrypted);
    } on UnsealException catch (e) {
      throw TextTutorImportException(TextTutorImportFailure.corrupt, e.message);
    } catch (e) {
      throw TextTutorImportException(
        TextTutorImportFailure.corrupt,
        e.toString(),
      );
    }
  }

  static TextTutorImportResult _resultFromBook(Book book, String name) {
    // PDF is special: refuse scanned/image-only files, never attempt OCR.
    if (book is PdfBook) {
      if (!book.hasTextLayer) {
        throw const TextTutorImportException(
          TextTutorImportFailure.noTextLayer,
        );
      }
      final text = book.pageTexts.map((page) => page.text).join('\n');
      return TextTutorImportResult(text: normalise(text), name: name);
    }

    // EPUB packages can contain OPF/NCX/nav XML in the reading order. Those
    // are package machinery, not study text — a few real books even carry
    // escaped markup that would otherwise show up as literal "<link …>".
    final htmlFiles = <TextFile>[
      for (final item in book.readingOrder)
        if (item.isHtml && _isContentDocument(item.name))
          for (final file in book.files.html)
            if (file.path == item.name) file,
    ];
    // Some formats have no explicit reading order; fall back to extraction
    // order rather than importing nothing.
    final files = htmlFiles.isEmpty ? book.files.html : htmlFiles;
    var text = normalise(
      files.map((file) => htmlToText(file.content)).join('\n'),
    );
    if (text.isEmpty) {
      // Defensive fallbacks for books whose content documents were parsed
      // differently by a provider or whose text sits in SVG/unusual markup.
      text = normalise(
        book.files.html.map((file) => htmlToText(file.content)).join('\n'),
      );
    }
    if (text.isEmpty) {
      text = normalise(book.files.html.map(documentTextOf).join('\n'));
    }
    return TextTutorImportResult(text: text, name: name);
  }

  static bool _looksLikeText(String text) {
    if (text.isEmpty) return false;
    var control = 0;
    for (final unit in text.codeUnits) {
      if (unit == 0xFFFD) return false;
      if (unit < 0x20 && unit != 0x0A && unit != 0x0D && unit != 0x09) {
        control++;
      }
    }
    return control * 20 < text.length; // under 5% control characters
  }

  /// Turns XHTML/HTML into lines. Block tags become line breaks so the
  /// TextTutor chunker sees sentences and lyric lines exactly as it does for
  /// pasted text.
  static String htmlToText(String html) {
    final document = parse(html);
    final body = document.body;
    final buffer = StringBuffer();

    void walk(dom.Node node) {
      if (node is dom.Text) {
        // Escaped markup (`&lt;link …&gt;`) becomes literal text once entities
        // are decoded. Never let tag-like strings reach the study text.
        buffer.write(node.text.replaceAll(_tagLike, ''));
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName ?? '';
      if (_skipTags.contains(tag)) return;
      final block = _blockTags.contains(tag);
      if (block) buffer.write('\n');
      for (final child in node.nodes) {
        walk(child);
      }
      if (block) buffer.write('\n');
    }

    final roots = body?.nodes ?? const <dom.Node>[];
    if (roots.isNotEmpty) {
      for (final node in roots) {
        walk(node);
      }
      return buffer.toString();
    }
    // Fragment or unusual XHTML without a <body>: walk the document element
    // but still skip <head> machinery.
    final root = document.documentElement;
    if (root == null) return '';
    for (final node in root.nodes) {
      if (node is dom.Element && (node.localName ?? '') == 'head') continue;
      walk(node);
    }
    return buffer.toString();
  }

  static final RegExp _tagLike = RegExp(r'<[^<>]*>');

  static const Set<String> _skipTags = {
    'head',
    'link',
    'meta',
    'style',
    'script',
    'noscript',
    'iframe',
    'object',
  };

  static bool _isContentDocument(String path) {
    final ext = p.extension(path).toLowerCase();
    return ext == '.html' || ext == '.htm' || ext == '.xhtml';
  }

  static const Set<String> _blockTags = {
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
  };

  /// CRLF/CR → LF, trim every line, drop empty lines. Keeps each original line
  /// as a boundary — that is what the chunker relies on for lyrics and
  /// one-sentence-per-line texts.
  static String normalise(String raw) {
    final unified = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = unified
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    return lines.join('\n').trim();
  }

  /// BOM-aware UTF-8/16/32, then strict UTF-8, then Japanese legacy encodings.
  static String _decodePlainText(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0xFE &&
        bytes[3] == 0xFF) {
      return const Utf32Decoder().convert(bytes);
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xFE &&
        bytes[2] == 0x00 &&
        bytes[3] == 0x00) {
      return const Utf32Decoder().convert(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return const Utf16Decoder().convert(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return const Utf16Decoder().convert(bytes);
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3));
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // Japanese plain-text files are frequently Shift_JIS or EUC-JP.
      try {
        return ShiftJISDecoder().convert(bytes);
      } catch (_) {
        try {
          return EucJPDecoder().convert(bytes);
        } catch (_) {
          throw const TextTutorImportException(
            TextTutorImportFailure.corrupt,
            'unknown text encoding',
          );
        }
      }
    }
  }
}
