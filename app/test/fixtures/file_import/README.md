# File-import test corpus

Real files used by `test/text_tutor/text_tutor_file_import_test.dart`. Tests read
them from disk, so no network is needed. Keep them small.

- `synthetic.txt`, `synthetic.txtz`, `synthetic-multilingual.fb2`,
  `vertical-writing-ja.epub` — unseal project test resources (MIT),
  https://github.com/KaiqueFarias09/unseal/tree/main/test/resources/books
- `chekhov-cp1251.fb2` — ebook_parser test fixture (legacy cp1251 encoding),
  https://github.com/maxweb4u/ebook_parser
- `accessible_epub_3.epub` — IDPF/W3C EPUB 3 sample (CC BY-SA 3.0),
  https://github.com/IDPF/epub3-samples — catches package-markup leakage.
- `wagahaiwa_nekodearu_sjis.txt` — Aozora Bunko, Natsume Soseki, *吾輩は猫である*
  (public domain in Japan), extracted from `789_ruby_5639.zip`. Shift_JIS.
  https://www.aozora.gr.jp/cards/000148/files/789_ruby_5639.zip
- `sample.pdf`, `sample-scanned.pdf`, `sample-password-protected.pdf` — FynePDF
  sample PDFs (CC0), https://github.com/fynepdf/Sample-PDF-files
- `test_book*` — clach04 sample reading media (LGPL-2.1),
  https://github.com/clach04/sample_reading_media — includes `.fb2.zip`, DOCX,
  ODT, MD, HTML, EPUB, TXTZ and an image-only PDF.

`accessible_epub_3.epub` is intentionally kept: its prose discusses EPUB markup
(`epub:type`, stylesheets), which verifies the cleaner does not over-strip real
text, while its package files used to leak literal `<link …>` tags before the
fix.
