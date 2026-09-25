import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/reply_subtitle.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

/// Minimal v3 dictionary with a few Japanese words + one kana reading.
void _buildZip(String dir) {
  final index = jsonEncode({'title': 'T', 'format': 3, 'revision': 't.1'});
  const rows = <List<dynamic>>[
    ['東京タワー', 'とうきょうタワー', 'place', '', 0, ['Tokyo Tower'], 1, ''],
    ['東京', 'とうきょう', 'place', '', 0, ['Tokyo'], 2, ''],
    ['鈴木', 'すずき', 'surname', '', 0, ['Suzuki'], 3, ''],
  ];
  final zip = Archive()
    ..addFile(ArchiveFile.string('index.json', index))
    ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
  File('$dir/t.zip').writeAsBytesSync(ZipEncoder().encode(zip)!);
}

void main() {
  late Directory tmp;
  late DictionaryStore store;
  late LookupEngine engine;

  /// Mirrors the app: walk from a render object down to the real
  /// [RenderParagraph] (SelectionArea wraps paragraphs in RenderMouseRegion).
  RenderParagraph? _firstParagraph(RenderObject? root) {
    if (root is RenderParagraph) return root;
    RenderParagraph? found;
    root?.visitChildren((child) {
      found ??= _firstParagraph(child);
    });
    return found;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_sub_lookup');
    _buildZip(tmp.path);
    store = DictionaryStore.open('${tmp.path}/t.db');
    importDictionaryZip('${tmp.path}/t.zip', store);
    engine = LookupEngine(store);
  });

  tearDown(() {
    store.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('tap on any character of a word resolves the FULL word',
      (tester) async {
    // Tap positions come from the REAL rendered paragraph (the same geometry
    // the app hit-tests against), so every character's exact pixel is tapped.
    const text = 'こんにちは、東京タワーへ。';
    const fontSize = 22.0;
    LookupResult? resolved;
    Rect? anchor;
    var missedTap = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReplySubtitles(
            sentences: [text],
            maxWidth: 350,
            fontSize: fontSize,
            minHeight: 110,
            lookupEngine: engine,
            onLookup: (r, a, tap, bubble) {
              resolved = r;
              anchor = a;
            },
            onMissedTap: () => missedTap = true,
          ),
        ),
      ),
    ));

    // Ground truth: ask the REAL rendered paragraph where each character sits
    // (identical to how the app itself hit-tests), then tap those pixels.
    // find.text→renderObject is a RenderMouseRegion under SelectionArea; walk
    // down to the actual RenderParagraph the app uses for hit-testing.
    final para = _firstParagraph(
        tester.element(find.text(text)).renderObject)!;

    // 東京タワー spans chars 6..10 — tap every one of its characters.
    for (final charIndex in [6, 7, 8, 9, 10]) {
      resolved = null;
      anchor = null;
      final charBox = para
          .getBoxesForSelection(
              TextSelection(baseOffset: charIndex, extentOffset: charIndex + 1))
          .first
          .toRect();
      await tester.tapAt(para.localToGlobal(charBox.center));
      await tester.pump();
      expect(resolved, isNotNull,
          reason: 'tap on char ${text[charIndex]} (idx $charIndex) must resolve');
      expect(resolved!.source, '東京タワー',
          reason: 'tap on char «${text[charIndex]}» must give the full word');
      expect(resolved!.primary.expression, '東京タワー');
      expect(anchor, isNotNull);
      final charBoxGlobal = charBox
          .shift(para.localToGlobal(Offset.zero))
          .inflate(1);
      expect(
          anchor!.overlaps(charBoxGlobal),
          isTrue,
          reason: 'idx $charIndex «${text[charIndex]}» anchor=$anchor '
              'charBoxGlobal=$charBoxGlobal');
    }

    // Negative control: へ (idx 11) follows the word — tapping it must NOT
    // resolve 東京タワー (it is not part of the headword). This fixture store
    // has no へ entry so it misses; with the real Jitendex the forward pass
    // resolves the へ particle instead (covered by engine unit tests).
    resolved = null;
    missedTap = false;
    final heBox = para
        .getBoxesForSelection(
            const TextSelection(baseOffset: 11, extentOffset: 12))
        .first
        .toRect();
    await tester.tapAt(para.localToGlobal(heBox.center));
    await tester.pump();
    expect(resolved, isNull);
    expect(missedTap, isTrue, reason: 'へ is a genuine miss, no mis-resolve');
  });

  testWidgets('kana reading resolves through the reading index',
      (tester) async {
    const text = 'すずきです';
    LookupResult? resolved;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReplySubtitles(
            sentences: [text],
            maxWidth: 350,
            fontSize: 22,
            minHeight: 110,
            lookupEngine: engine,
            onLookup: (r, a, tap, bubble) => resolved = r,
          ),
        ),
      ),
    ));
    final para = _firstParagraph(
        tester.element(find.text(text)).renderObject)!;
    final charBox = para
        .getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: 2))
        .first
        .toRect();
    await tester.tapAt(para.localToGlobal(charBox.center));
    await tester.pump();
    expect(resolved, isNotNull);
    expect(resolved!.source, 'すずき');
    expect(resolved!.primary.expression, '鈴木');
  });

  testWidgets('tap on Latin text does not resolve (miss → onMissedTap)',
      (tester) async {
    var missed = false;
    LookupResult? resolved;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReplySubtitles(
            sentences: ['hello world'],
            maxWidth: 350,
            fontSize: 22,
            minHeight: 110,
            lookupEngine: engine,
            onLookup: (r, a, tap, bubble) => resolved = r,
            onMissedTap: () => missed = true,
          ),
        ),
      ),
    ));
    final textRect = tester.getRect(find.text('hello world'));
    await tester.tapAt(textRect.center);
    await tester.pump();
    expect(resolved, isNull);
    expect(missed, isTrue);
  });

  testWidgets('no engine → no gesture handler, plain render works',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ReplySubtitles(
            sentences: ['日本語のテスト'],
            maxWidth: 350,
          ),
        ),
      ),
    ));
    expect(find.text('日本語のテスト'), findsOneWidget);
  });
}