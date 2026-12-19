import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/word_lookup_popup.dart';

/// Builds a LookupResult whose primary entry carries a Jitendex-shaped
/// structured glossary (POS + senses + note + example + forms + attribution).
LookupResult furuiResult() {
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
                                    'data': {'content': 'sense-note-label'},
                                    'content': 'Note',
                                  },
                                  {
                                    'tag': 'div',
                                    'data': {'content': 'sense-note-content'},
                                    'content': 'of things, not people',
                                  },
                                ],
                              },
                              {
                                'tag': 'div',
                                'data': {'content': 'example-sentence'},
                                'content': [
                                  {
                                    'tag': 'div',
                                    'data': {'content': 'example-sentence-a'},
                                    'content': '机はもう古い。',
                                  },
                                  {
                                    'tag': 'div',
                                    'data': {'content': 'example-sentence-b'},
                                    'content': 'The desk is already old.',
                                  },
                                ],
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
  final entry = TermEntry.tryParse(row)!;
  return LookupResult(source: '古い', start: 0, end: 2, entries: [entry]);
}

void main() {
  testWidgets('popup renders structured senses, not a mangled blob', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: WordLookupPopup(result: furuiResult())),
      ),
    );

    // POS label, numbered senses with ", "-separated glosses …
    expect(find.text('adjective'), findsOneWidget);
    expect(find.text('1. old, aged'), findsOneWidget);
    expect(find.text('2. long'), findsOneWidget);
    // … note on its own line …
    expect(find.text('Note: of things, not people'), findsOneWidget);
    // … example pair …
    expect(find.text('例 机はもう古い。'), findsOneWidget);
    expect(find.text('The desk is already old.'), findsOneWidget);
    // … variant spellings …
    expect(find.text('Also: 旧い'), findsOneWidget);
    // … and NO blob: glosses must not be jammed into one run …
    expect(find.textContaining('oldaged'), findsNothing);
    expect(find.textContaining('JMdict'), findsNothing);
    expect(find.textContaining('Tatoeba'), findsNothing);
  });

  testWidgets('popup falls back to flat list for plain glossaries', (
    tester,
  ) async {
    final entry = TermEntry.tryParse([
      '猫',
      'ねこ',
      '',
      '',
      0,
      ['cat', 'feline'],
      1,
      '',
    ])!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WordLookupPopup(
            result: LookupResult(
              source: '猫',
              start: 0,
              end: 1,
              entries: [entry],
            ),
          ),
        ),
      ),
    );
    // The marker and its text are separate widgets now, so a wrapped sense aligns
    // under the text instead of under the digit. Joining them back into one
    // string would undo that.
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('cat'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('feline'), findsOneWidget);
  });

  testWidgets('translation API POS is a tag, not a numbered sense', (
    tester,
  ) async {
    // Google supplies "pronoun:" as the first gloss. It labels the word; it is
    // NOT a translation, so it must not become "1. pronoun" in the sense list.
    final entry = TermEntry.tryParse([
      'Meine',
      '',
      '',
      '',
      0,
      ['pronoun:', 'Mine', 'my'],
      0,
      '',
    ])!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WordLookupPopup(
            result: LookupResult(
              source: 'Meine',
              start: 0,
              end: 5,
              entries: [entry],
            ),
          ),
        ),
      ),
    );
    expect(find.text('pronoun'), findsOneWidget);
    expect(find.text('pronoun:'), findsNothing);
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('my'), findsOneWidget);
    expect(find.text('3.'), findsNothing);
  });

  testWidgets('speaker button fires onSpeak', (tester) async {
    var spoken = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WordLookupPopup(result: furuiResult(), onSpeak: () => spoken++),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('speak-lookup-word')));
    expect(spoken, 1);
  });

  testWidgets('close button fires onClose', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WordLookupPopup(
            result: furuiResult(),
            onClose: () => closed = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(closed, isTrue);
  });
}
