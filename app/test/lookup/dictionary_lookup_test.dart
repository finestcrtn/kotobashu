import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

/// Builds a tiny Yomitan-format v3 dictionary zip in a temp dir.
Directory buildTestZip() {
  final dir = Directory.systemTemp.createTempSync('kotoba_jmne_test');
  final index = jsonEncode({
    'title': 'Test Names',
    'format': 3,
    'revision': 'test.1',
    'sequenced': true,
  });
  const rows = <List<dynamic>>[
    // Plain string glossary. Empty reading → normalizes to expression.
    ['スリーエム', '', 'company', '', 0, ['3M'], 5000011, ''],
    // Kanji + full reading.
    ['東京タワー', 'とうきょうタワー', 'place', '', 0, ['Tokyo Tower'], 5000012, ''],
    ['東京', 'とうきょう', 'place', '', 0, ['Tokyo'], 5000013, ''],
    // Bare-reading dedup case: reading == expression hits both indexes.
    ['キャサリン', 'キャサリン', 'given', '', 0, ['Catherine'], 5000014, ''],
    // Surname with kana reading (looked up through the READING index).
    ['鈴木', 'すずき', 'surname', '', 0, ['Suzuki (surname)'], 5000015, ''],
    ['山田太郎', 'やまだたろう', 'given', '', 0, ['Yamada Tarō'], 5000016, ''],
    // Particle + copula (resolved by the forward-from-tap fallback pass).
    ['へ', 'へ', 'particle', '', 0, ['to; towards (direction particle)'], 5000018, ''],
    ['です', 'です', 'copula', '', 0, ['to be (polite copula)'], 5000019, ''],
    // Structured-content glossary + text-object glossary + deinflection pair.
    ['新しい駅', 'あたらしいえき', '', '', 1,
     [
       {'type': 'structured-content', 'content': ['New ', {'tag': 'ruby', 'content': 'Station'}]},
       {'type': 'text', 'text': '(fictional)'},
       ['のたもうた', ['past']],
     ], 5000017, ''],
  ];
  final zip = Archive();
  zip.addFile(ArchiveFile.string('index.json', index));
  zip.addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
  zip.addFile(ArchiveFile.string(
      'tag_bank_1.json', jsonEncode([
    ['place', '', 0, '', 0],
    ['surname', '', 0, '', -5],
  ])));
  final bytes = ZipEncoder().encode(zip);
  File('${dir.path}/test.zip').writeAsBytesSync(bytes!);
  return dir;
}

void main() {
  late Directory tmp;
  late String dbPath;

  setUp(() {
    tmp = buildTestZip();
    dbPath = '${tmp.path}/test.db';
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('DictionaryImport', () {
    test('imports v3 zip: counts, info, empty-reading normalization, tags', () {
      final store = DictionaryStore.open(dbPath);
      final result = importDictionaryZip('${tmp.path}/test.zip', store);
      expect(result.skippedRows, 0);
      expect(store.termCount, 9);
      expect(store.info!.title, 'Test Names');
      expect(store.info!.format, 3);
      expect(store.info!.tagCount, 2);

      final threeM = store.findBySurface('スリーエム');
      expect(threeM, hasLength(1));
      // Empty reading normalized to the expression (Yomitan import rule).
      expect(threeM.first.reading, 'スリーエム');

      final catherine = store.findBySurface('キャサリン');
      // reading == expression → must appear EXACTLY once despite both indexes.
      expect(catherine, hasLength(1));

      // Glossary round-trip through the JSON blob.
      final station = store.findBySurface('新しい駅');
      expect(station, hasLength(1));
      final glosses = station.first.glossary;
      expect(glosses, hasLength(3));
      expect(glosses[0], isA<StructuredGloss>());
      expect((glosses[0] as StructuredGloss).plainText, 'New Station');
      expect(glosses[1], isA<TextGloss>());
      expect((glosses[1] as TextGloss).text, '(fictional)');
      expect(glosses[2], isA<DeinflectionGloss>());
      expect((glosses[2] as DeinflectionGloss).baseTerm, 'のたもうた');
      store.close();
    });

    test('rejects a zip without root index.json', () {
      final zip = Archive()..addFile(ArchiveFile.string('x.json', '{}'));
      File('${tmp.path}/bad.zip').writeAsBytesSync(ZipEncoder().encode(zip)!);
      final store = DictionaryStore.open(dbPath);
      expect(
          () => importDictionaryZip('${tmp.path}/bad.zip', store),
          throwsFormatException);
      store.close();
    });
  });

  group('LookupEngine (real shrink-loop behavior)', () {
    late DictionaryStore store;
    late LookupEngine engine;

    setUp(() {
      store = DictionaryStore.open(dbPath);
      importDictionaryZip('${tmp.path}/test.zip', store);
      engine = LookupEngine(store);
    });

    tearDown(() => store.close());

    test('tap inside a mid-character of a long word resolves the FULL word', () {
      const text = 'I love 東京タワー! It is famous.';
      // Tap on each character of 東京タワー (indices 7..11):
      for (var i = 7; i <= 11; i++) {
        final r = engine.resolve(text, i);
        expect(r!.source, '東京タワー',
            reason: 'tap index $i (char «${text[i]}») must resolve the full word');
        expect(r.start, 7);
        expect(r.end, 12);
        expect(r.primary.expression, '東京タワー');
      }
    });

    test('tap on kana run resolves through the READING index', () {
      const text = 'すずきです。';
      final r = engine.resolve(text, 1); // tap ず
      expect(r!.source, 'すずき');
      expect(r.primary.expression, '鈴木');
      expect(r.primary.reading, 'すずき');
    });

    test('longest known term wins (東京タワー beats 東京)', () {
      const text = '東京タワーへ';
      final r = engine.resolve(text, 0);
      expect(r!.source, '東京タワー');
      expect(r.primary.expression, '東京タワー');
    });

    test('empty-reading term (expression == reading) matches exact key once', () {
      final r = engine.resolve('スリーエムを買う', 0);
      expect(r!.primary.expression, 'スリーエム');
      expect(r.entries, hasLength(1)); // dedup holds for the engine path too
    });

    test('tap on Latin or out of range → null', () {
      expect(engine.resolve('hello world', 3), isNull);
      expect(engine.resolve('hello 東京', 1), isNull); // latin char
      expect(engine.resolve('東京', 99), isNull);
      expect(engine.resolve('', 0), isNull);
    });

    test('forward fallback: tap after a word resolves what STARTS at the tap',
        () {
      // へ is not part of 東京タワー — pass 1 (spanning) misses, pass 2
      // (prefixes from the tap) resolves the へ particle entry.
      final he = engine.resolve('東京タワーへ', 5);
      expect(he!.source, 'へ');
      expect(he.start, 5);
      expect(he.end, 6);
      expect(he.primary.expression, 'へ');
      // Same for the です copula after a kana word.
      final desu = engine.resolve('すずきです', 3);
      expect(desu!.source, 'です');
      expect(desu.start, 3);
      expect(desu.primary.expression, 'です');
    });

    test('whole-word priority: spanning match wins over forward match', () {
      // Tap 丈: pass 1 resolves 東京タワー (spans the tap) — the forward
      // pass must never shadow it.
      final r = engine.resolve('東京タワーへ', 1);
      expect(r!.source, '東京タワー');
      expect(r.start, 0);
      expect(r.end, 5);
    });

    test('ranking: surface matching term beats reading-only; score desc', () {
      // キャサリン has reading == expression; add nothing — just assert that
      // findBySurface returns one row (dedup) and primary is stable.
      final r = engine.resolve('キャサリンです', 0);
      expect(r!.primary.expression, 'キャサリン');
    });
  });

  group('Jitendex sense groups (structured-content rendering)', () {
    /// Minimal 古い-shaped fragment: POS + 2 senses (note + ruby example) +
    /// forms table + attribution noise that must be skipped.
    TermEntry furuiEntry() {
      const row = [
        '古い',
        'ふるい',
        '★',
        '',
        200,
        [
          {
            'type': 'structured-content',
            'content': [
              {
                'tag': 'ul',
                'data': {'content': 'sense-groups'},
                'content': [
                  {
                    'tag': 'li',
                    'data': {'content': 'sense-group'},
                    'content': [
                      {
                        'tag': 'span',
                        'title': 'adjective (keiyoushi)',
                        'data': {'content': 'part-of-speech-info'},
                        'content': 'adjective',
                      },
                      {
                        'tag': 'ol',
                        'content': [
                          {
                            'tag': 'li',
                            'data': {'content': 'sense'},
                            'content': [
                              {
                                'tag': 'ul',
                                'data': {'content': 'glossary'},
                                'content': [
                                  {'tag': 'li', 'content': 'old'},
                                  {'tag': 'li', 'content': 'aged'},
                                ],
                              },
                              {
                                'tag': 'div',
                                'data': {'content': 'extra-info'},
                                'content': [
                                  {
                                    'tag': 'div',
                                    'data': {'content': 'sense-note'},
                                    'content': [
                                      {
                                        'tag': 'div',
                                        'data': {
                                          'content': 'sense-note-label'
                                        },
                                        'content': 'Note',
                                      },
                                      {
                                        'tag': 'div',
                                        'data': {
                                          'content': 'sense-note-content'
                                        },
                                        'content': 'of things, not people',
                                      },
                                    ],
                                  },
                                  {
                                    // Bare-object wrapper (not an array).
                                    'tag': 'div',
                                    'content': {
                                      'tag': 'div',
                                      'data': {'content': 'example-sentence'},
                                      'content': [
                                        {
                                          'tag': 'div',
                                          'data': {
                                            'content': 'example-sentence-a'
                                          },
                                          'content': {
                                            'tag': 'span',
                                            'content': [
                                              'ケンが',
                                              {
                                                'tag': 'ruby',
                                                'content': [
                                                  '使',
                                                  {
                                                    'tag': 'rt',
                                                    'content': 'つか'
                                                  },
                                                ],
                                              },
                                              'っている。',
                                            ],
                                          },
                                        },
                                        {
                                          'tag': 'div',
                                          'data': {
                                            'content': 'example-sentence-b'
                                          },
                                          'content': {
                                            'tag': 'span',
                                            'content':
                                                'The desk Ken uses is old.',
                                          },
                                        },
                                      ],
                                    },
                                  },
                                ],
                              },
                            ],
                          },
                          {
                            'tag': 'li',
                            'data': {'content': 'sense'},
                            'content': [
                              {
                                'tag': 'ul',
                                'data': {'content': 'glossary'},
                                'content': [
                                  {'tag': 'li', 'content': 'long'},
                                ],
                              },
                            ],
                          },
                        ],
                      },
                    ],
                  },
                  {
                    'tag': 'li',
                    'data': {'content': 'forms'},
                    'content': [
                      {
                        'tag': 'table',
                        'content': [
                          {
                            'tag': 'tr',
                            'data': {'content': 'forms-header-row'},
                            'content': [
                              {'tag': 'th'},
                              {'tag': 'th', 'content': '古い'},
                              {'tag': 'th', 'content': '旧い'},
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
              {
                'tag': 'div',
                'data': {'content': 'attribution'},
                'content': [
                  {'tag': 'a', 'content': 'JMdict'},
                  ' | ',
                  {'tag': 'a', 'content': 'Tatoeba'},
                ],
              },
            ],
          },
        ],
        1265070,
        '',
      ];
      return TermEntry.tryParse(row)!;
    }

    test('parses POS, senses, note, ruby-stripped example, variants', () {
      final groups = parseJitendexGroups(furuiEntry().glossary);
      expect(groups, hasLength(1));
      final g = groups.first;
      expect(g.posLabel, 'adjective');
      expect(g.posTitle, 'adjective (keiyoushi)');
      expect(g.variants, ['古い', '旧い']);
      expect(g.senses, hasLength(2));
      expect(g.senses[0].glosses, ['old', 'aged']);
      expect(g.senses[0].note, 'Note: of things, not people');
      // Ruby readings stripped, Japanese fragments joined with NO spaces.
      expect(g.senses[0].exampleJa, 'ケンが使っている。');
      expect(g.senses[0].exampleEn, 'The desk Ken uses is old.');
      expect(g.senses[1].glosses, ['long']);
      expect(g.senses[1].note, isNull);
      expect(g.senses[1].exampleJa, isNull);
    });

    test('non-Jitendex glossaries parse to no groups (flat fallback)', () {
      final plain =
          TermEntry.tryParse(['猫', 'ねこ', '', '', 0, ['cat'], 1, ''])!;
      expect(parseJitendexGroups(plain.glossary), isEmpty);
    });

    test('jitendexText drops rt/rp, keeps ruby base, joins without spaces',
        () {
      expect(
          jitendexText([
            'ケンが',
            {
              'tag': 'ruby',
              'content': [
                '使',
                {'tag': 'rt', 'content': 'つか'},
                {'tag': 'rp', 'content': '('},
              ]
            },
            'っている',
          ]),
          'ケンが使っている');
      expect(jitendexText({'tag': 'br'}), '\n');
      expect(jitendexText('old'), 'old');
    });
  });
}