// File imports for TextTutor: every supported format becomes plain text that
// goes through the same path as pasted text. Fixtures are real files kept in
// test/fixtures/file_import so tests never need the network.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_file_import.dart';

Future<Uint8List> fixture(String name) =>
    File('test/fixtures/file_import/$name').readAsBytes();

Matcher failsWith(TextTutorImportFailure kind) => throwsA(
  isA<TextTutorImportException>().having((e) => e.kind, 'kind', kind),
);

void main() {
  test('UTF-8 txt keeps Japanese text and line boundaries', () async {
    final result = await TextTutorFileImport.read(
      bytes: await fixture('synthetic.txt'),
      name: 'synthetic.txt',
    );
    expect(result.name, 'synthetic.txt');
    expect(result.text, contains('unseal TXT Fixture'));
    expect(result.text, contains('漢字'));
    expect(result.text.split('\n').length, greaterThan(3));
  });

  test('Shift_JIS Japanese text is decoded, not mojibake', () async {
    final result = await TextTutorFileImport.read(
      bytes: await fixture('wagahaiwa_nekodearu_sjis.txt'),
      name: 'wagahaiwa_nekodearu_sjis.txt',
    );
    expect(result.text, contains('吾輩は猫である'));
    expect(result.text, contains('夏目漱石'));
    expect(result.text, isNot(contains('\ufffd')));
  });

  test('UTF-8 BOM, UTF-16 and UTF-32 BOMs are stripped', () async {
    final source = '今日はいい天気ですね。\nまた明日。';
    final utf8Bom = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(source)];
    expect(
      (await TextTutorFileImport.read(
        bytes: Uint8List.fromList(utf8Bom),
        name: 'a.txt',
      )).text,
      source,
    );

    final utf16le = <int>[
      0xFF,
      0xFE,
      ...source.codeUnits.expand((unit) => [unit & 0xFF, unit >> 8]),
    ];
    expect(
      (await TextTutorFileImport.read(
        bytes: Uint8List.fromList(utf16le),
        name: 'a.txt',
      )).text,
      source,
    );

    final utf16be = <int>[
      0xFE,
      0xFF,
      ...source.codeUnits.expand((unit) => [unit >> 8, unit & 0xFF]),
    ];
    expect(
      (await TextTutorFileImport.read(
        bytes: Uint8List.fromList(utf16be),
        name: 'a.txt',
      )).text,
      source,
    );
  });

  test(
    'EPUB (incl. Japanese vertical writing) imports readable text',
    () async {
      final small = await TextTutorFileImport.read(
        bytes: await fixture('test_book_epub.epub'),
        name: 'test_book_epub.epub',
      );
      expect(small.text, contains('A test paragraph.'));

      final ja = await TextTutorFileImport.read(
        bytes: await fixture('vertical-writing-ja.epub'),
        name: 'vertical-writing-ja.epub',
      );
      expect(ja.text, contains('宮沢賢治'));
      expect(ja.text, contains('ガリ版の話'));
    },
  );

  test(
    'FB2, FB2.zip, TXTZ, DOCX, ODT, Markdown and HTML import as text',
    () async {
      final cases = <(String, String)>[
        ('synthetic-multilingual.fb2', 'Português'),
        ('chekhov-cp1251.fb2', 'ПАЛАТА'),
        ('test_book.fb2.zip', 'A test paragraph.'),
        ('synthetic.txtz', 'TXTZ chapter'),
        ('test_book_docx.docx', 'A test paragraph.'),
        ('test_book_odt.odt', 'A test paragraph.'),
        ('test_book_md.md', 'A test paragraph.'),
        ('test_book_html.html', 'A test paragraph.'),
      ];
      for (final (name, expected) in cases) {
        final result = await TextTutorFileImport.read(
          bytes: await fixture(name),
          name: name,
        );
        expect(result.text, contains(expected), reason: 'failed for $name');
        expect(result.text, isNot(contains('<h1')), reason: 'tags in $name');
      }
    },
  );

  test('no HTML/package markup leaks into imported text', () async {
    final names = <String>[
      'synthetic.txt',
      'wagahaiwa_nekodearu_sjis.txt',
      'test_book_epub.epub',
      'vertical-writing-ja.epub',
      'accessible_epub_3.epub',
      'synthetic-multilingual.fb2',
      'chekhov-cp1251.fb2',
      'test_book.fb2.zip',
      'synthetic.txtz',
      'test_book_docx.docx',
      'test_book_odt.odt',
      'test_book_md.md',
      'test_book_html.html',
      'sample.pdf',
    ];
    // A book ABOUT EPUB legitimately discusses `epub:type` and stylesheets in
    // prose, so only literal markup/entity remnants count as leakage here.
    final bad = <String>[
      '<',
      '>',
      '&lt;',
      '&gt;',
      '<?xml',
      '<link',
      '<p>',
      'xmlns=',
    ];
    for (final name in names) {
      final result = await TextTutorFileImport.read(
        bytes: await fixture(name),
        name: name,
      );
      for (final token in bad) {
        expect(
          result.text,
          isNot(contains(token)),
          reason: '$token leaked from $name',
        );
      }
    }
  });

  test(
    'PDF with a text layer imports; scanned and encrypted PDFs are refused',
    () async {
      final pdf = await TextTutorFileImport.read(
        bytes: await fixture('sample.pdf'),
        name: 'sample.pdf',
      );
      expect(pdf.text, contains('Portable Document Format'));

      await expectLater(
        TextTutorFileImport.read(
          bytes: await fixture('sample-scanned.pdf'),
          name: 'sample-scanned.pdf',
        ),
        failsWith(TextTutorImportFailure.noTextLayer),
      );
      await expectLater(
        TextTutorFileImport.read(
          bytes: await fixture('sample-password-protected.pdf'),
          name: 'sample-password-protected.pdf',
        ),
        failsWith(TextTutorImportFailure.encrypted),
      );
    },
  );

  test('failures are typed and never crash', () async {
    await expectLater(
      TextTutorFileImport.read(bytes: Uint8List(0), name: 'a.txt'),
      failsWith(TextTutorImportFailure.emptyDocument),
    );
    await expectLater(
      TextTutorFileImport.read(
        bytes: Uint8List(TextTutorFileImport.maxBytes + 1),
        name: 'a.txt',
      ),
      failsWith(TextTutorImportFailure.tooLarge),
    );
    await expectLater(
      TextTutorFileImport.read(
        bytes: Uint8List.fromList([1, 2, 3]),
        name: 'a.exe',
      ),
      failsWith(TextTutorImportFailure.unsupportedFormat),
    );
    await expectLater(
      TextTutorFileImport.read(
        bytes: Uint8List.fromList([0x00, 0x01, 0x02, 0x03, 0xFF, 0xFE]),
        name: 'broken.pdf',
      ),
      failsWith(TextTutorImportFailure.corrupt),
    );
  });

  test(
    'files without an extension (Android providers) are sniffed by bytes',
    () async {
      final epub = await TextTutorFileImport.read(
        bytes: await fixture('test_book_epub.epub'),
        name: 'book',
      );
      expect(epub.text, contains('A test paragraph.'));

      final fb2 = await TextTutorFileImport.read(
        bytes: await fixture('chekhov-cp1251.fb2'),
        name: 'book',
      );
      expect(fb2.text, contains('ПАЛАТА'));

      final sjis = await TextTutorFileImport.read(
        bytes: await fixture('wagahaiwa_nekodearu_sjis.txt'),
        name: 'book',
      );
      expect(sjis.text, contains('吾輩は猫である'));

      final pdf = await TextTutorFileImport.read(
        bytes: await fixture('sample.pdf'),
        name: 'book',
      );
      expect(pdf.text, contains('Portable Document Format'));

      await expectLater(
        TextTutorFileImport.read(
          bytes: Uint8List.fromList([0x00, 0x01, 0x02, 0x03, 0xFF]),
          name: 'book',
        ),
        failsWith(TextTutorImportFailure.unsupportedFormat),
      );
    },
  );

  test('text inside SVG elements is kept (fixed-layout EPUB text)', () {
    final text = TextTutorFileImport.normalise(
      TextTutorFileImport.htmlToText(
        '<html><body><svg><text>SVGの文字。</text></svg>'
        '<p>普通の文。</p></body></html>',
      ),
    );
    expect(text, contains('SVGの文字。'));
    expect(text, contains('普通の文。'));
  });

  test('htmlToText turns block tags into lines and drops scripts', () {
    final text = TextTutorFileImport.htmlToText(
      '<html><head><script>bad()</script></head><body>'
      '<h1>Title</h1><p>First &amp; second.</p>'
      '<p>Third<br>line.</p></body></html>',
    );
    final lines = TextTutorFileImport.normalise(text).split('\n');
    expect(lines, ['Title', 'First & second.', 'Third', 'line.']);
    expect(text, isNot(contains('bad()')));
  });

  test('escaped markup in a document becomes plain text, not tags', () {
    final text = TextTutorFileImport.normalise(
      TextTutorFileImport.htmlToText(
        '<html><head><link rel="stylesheet" href="style.css"/></head>'
        '<body><p>&lt;link rel=&quot;stylesheet&quot; href=&quot;style&quot;/&gt;</p>'
        '<p>Real prose.</p></body></html>',
      ),
    );
    expect(text, 'Real prose.');
    expect(text, isNot(contains('<')));
    expect(text, isNot(contains('href=')));
  });

  test('normalise handles CRLF and drops blank lines', () {
    expect(TextTutorFileImport.normalise('  a  \r\n\r\n b\r c  \n'), 'a\nb\nc');
  });
}
