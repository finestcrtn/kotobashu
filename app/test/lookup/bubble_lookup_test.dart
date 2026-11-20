// Word lookup is no longer exclusive to the AI reply bubble. These tests pin
// that the SAME tap → character → word behaviour also works on the user's own
// bubble (plain, "good" and corrected states) and on every bubble in the
// full-session message list — both the user's and the assistant's.
//
// Tap positions come from the REAL rendered [RenderParagraph] (the same object
// the app hit-tests), so a broken pixel→character mapping fails here rather
// than silently looking up the wrong word.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/features/chat/chat_history.dart';
import 'package:kotoba/src/features/chat/message.dart';
import 'package:kotoba/src/features/chat/user_turn_card.dart';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void _buildZip(String dir) {
  final index = jsonEncode({'title': 'T', 'format': 3, 'revision': 't.1'});
  const rows = <List<dynamic>>[
    [
      '東京タワー',
      'とうきょうタワー',
      'place',
      '',
      0,
      ['Tokyo Tower'],
      1,
      '',
    ],
    [
      '東京',
      'とうきょう',
      'place',
      '',
      0,
      ['Tokyo'],
      2,
      '',
    ],
  ];
  final zip = Archive()
    ..addFile(ArchiveFile.string('index.json', index))
    ..addFile(ArchiveFile.string('term_bank_1.json', jsonEncode(rows)));
  File('$dir/t.zip').writeAsBytesSync(ZipEncoder().encode(zip));
}

RenderParagraph _paraOf(WidgetTester tester, Finder finder) {
  final ro = tester.element(finder).renderObject;
  if (ro is RenderParagraph) return ro;
  RenderParagraph? found;
  ro?.visitChildren((child) {
    found ??= _walk(child);
  });
  return found!;
}

RenderParagraph? _walk(RenderObject? root) {
  if (root is RenderParagraph) return root;
  RenderParagraph? found;
  root?.visitChildren((child) {
    found ??= _walk(child);
  });
  return found;
}

Future<void> _tapChar(
  WidgetTester tester,
  RenderParagraph para,
  int charIndex,
) async {
  final box = para
      .getBoxesForSelection(
        TextSelection(baseOffset: charIndex, extentOffset: charIndex + 1),
      )
      .first
      .toRect();
  await tester.tapAt(para.localToGlobal(box.center));
  await tester.pump();
}

void main() {
  late Directory tmp;
  late DictionaryStore store;
  late LookupEngine engine;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_bubble_lookup');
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

  group('user bubble (main page)', () {
    testWidgets('plain bubble resolves the tapped word', (tester) async {
      const text = '東京タワー';
      LookupResult? resolved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: UserTurnCard(
                text: text,
                lookupEngine: engine,
                onLookup: (r, _, _, _) => resolved = r,
              ),
            ),
          ),
        ),
      );

      final para = _paraOf(tester, find.text(text));
      // Tap every character — each must yield the FULL headword.
      for (var i = 0; i < text.length; i++) {
        resolved = null;
        await _tapChar(tester, para, i);
        expect(resolved, isNotNull, reason: 'tap idx $i must resolve');
        expect(resolved!.source, '東京タワー');
      }
    });

    testWidgets('good (checked, clean) bubble resolves the tapped word', (
      tester,
    ) async {
      const text = '東京タワー';
      LookupResult? resolved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: UserTurnCard(
                text: text,
                correction: const UserCorrection(
                  corrected: text,
                  explanations: [],
                  hasMistakes: false,
                ),
                lookupEngine: engine,
                onLookup: (r, _, _, _) => resolved = r,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final para = _paraOf(tester, find.text(text));
      await _tapChar(tester, para, 2);
      expect(resolved, isNotNull);
      expect(resolved!.source, '東京タワー');
    });

    testWidgets('corrected (diff) bubble resolves the tapped word', (
      tester,
    ) async {
      const original = '東京タワーへ';
      const corrected = '東京タワーに';
      final correction = UserCorrection(
        corrected: corrected,
        explanations: const ['particle'],
        hasMistakes: true,
      );
      final displayed = correction.segments(original).map((s) => s.text).join();
      LookupResult? resolved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: UserTurnCard(
                text: original,
                correction: correction,
                lookupEngine: engine,
                onLookup: (r, _, _, _) => resolved = r,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final para = _paraOf(
        tester,
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText() == displayed,
        ),
      );
      await _tapChar(tester, para, displayed.indexOf('東'));
      expect(resolved, isNotNull);
      expect(resolved!.source, '東京タワー');
    });

    testWidgets('no engine → plain bubble, no lookup', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: UserTurnCard(text: '東京タワー')),
          ),
        ),
      );
      expect(find.text('東京タワー'), findsOneWidget);
    });
  });

  group('full-session message list', () {
    LookupResult? resolved;

    Future<void> pumpHistory(WidgetTester tester, {LookupEngine? eng}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatHistoryView(
              messages: [
                ChatMessage(role: MessageRole.user, text: '東京タワー'),
                ChatMessage(role: MessageRole.assistant, text: '東京タワー'),
              ],
              onReplay: (_, _, _) async {},
              onClose: () {},
              targetLang: 'ja',
              nativeLang: 'en',
              lookupEngine: eng,
              onLookup: (r, _, _, _) => resolved = r,
            ),
          ),
        ),
      );
    }

    setUp(() => resolved = null);

    testWidgets('user message bubble resolves the tapped word', (tester) async {
      await pumpHistory(tester, eng: engine);
      final para = _paraOf(tester, find.text('東京タワー').first);
      await _tapChar(tester, para, 2);
      expect(resolved, isNotNull);
      expect(resolved!.source, '東京タワー');
    });

    testWidgets('assistant message bubble resolves the tapped word', (
      tester,
    ) async {
      await pumpHistory(tester, eng: engine);
      final para = _paraOf(tester, find.text('東京タワー').last);
      await _tapChar(tester, para, 3);
      expect(resolved, isNotNull);
      expect(resolved!.source, '東京タワー');
    });

    testWidgets('no engine → bubbles render without lookup', (tester) async {
      await pumpHistory(tester);
      expect(find.text('東京タワー'), findsNWidgets(2));
      expect(resolved, isNull);
    });
  });
}
