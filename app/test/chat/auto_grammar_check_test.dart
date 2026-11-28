// Grammar proofreading used to run unconditionally after every reply. It is
// now opt-in: off by default, on via the settings switch, and with a manual
// "Check grammar" action under the last user bubble only while it is off.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';
import 'package:kotoba/src/features/chat/user_turn_card.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kotoba_grammar_switch_');
    AutoGrammarCheckController.enabled.value = false;
  });

  tearDown(() async {
    AutoGrammarCheckController.enabled.value = false;
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  test('default is off, even for an old or hand-edited config', () {
    expect(kConfigAutoGrammarCheck, 'autoGrammarCheck');
    AutoGrammarCheckController.setFromConfig(null);
    expect(AutoGrammarCheckController.enabled.value, isFalse);
    AutoGrammarCheckController.setFromConfig('true');
    expect(AutoGrammarCheckController.enabled.value, isFalse);
    AutoGrammarCheckController.setFromConfig(true);
    expect(AutoGrammarCheckController.enabled.value, isTrue);
  });

  testWidgets('the settings switch flips in the open menu both ways', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatPage(
          storageRoot: temp.path,
          bootLlm: false,
          paths: AppPaths(
            dataRoot: temp.path,
            modelsRoot: '${temp.path}/models',
            cacheRoot: '${temp.path}/cache',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final tile = find.ancestor(
      of: find.text('Auto grammar check'),
      matching: find.byType(SwitchListTile),
    );
    expect(tile, findsOneWidget);
    final sw = find.descendant(of: tile, matching: find.byType(Switch));
    expect(tester.widget<Switch>(sw).value, isFalse);

    await tester.tap(sw);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(AutoGrammarCheckController.enabled.value, isTrue);
    expect(tester.widget<Switch>(sw).value, isTrue);

    await tester.tap(sw);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(AutoGrammarCheckController.enabled.value, isFalse);
    expect(tester.widget<Switch>(sw).value, isFalse);
  });

  test('the auto call is gated and the manual button is its inverse', () {
    final chat = File('lib/src/features/chat/chat_page.dart')
        .readAsStringSync();
    expect(chat, contains('if (_autoGrammarCheck &&'));
    expect(chat, contains("ValueKey('check-grammar-button')"));
    expect(chat, contains("'Check for mistakes'"));
    expect(chat, contains("'Checked'"));
    expect(chat, contains("ValueKey('grammar-loading')"));
    expect(chat, contains('grammarChecked'));
    expect(chat, contains('turnIndex: msg.turnIndex'));
    expect(chat, contains('id: msg.id'));
    expect(chat, contains('_checkCorrection('));
    expect(chat, contains('CORRECT-RETRY'));
    expect(chat, contains('hasCorrectionDiff('));
    expect(chat, contains('kConfigAutoGrammarCheck'));
    expect(chat, contains('bool? autoGrammarCheck,'));
    expect(chat, contains('cfg[kConfigAutoGrammarCheck] = autoGrammarCheck'));

    final startup = File('lib/src/app_startup.dart').readAsStringSync();
    expect(startup, contains('kConfigAutoGrammarCheck: false'));

    final card = File(
      'lib/src/features/chat/user_turn_card.dart',
    ).readAsStringSync();
    expect(card, contains('void didUpdateWidget(covariant UserTurnCard'));
    expect(card, contains('_anim.forward(from: 0)'));
    expect(card, contains('_UserState.explained'));
  });

  testWidgets('a verdict attached later appears in the existing bubble', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: UserTurnCard(
              key: const ValueKey('user-same'),
              text: '寿司を好きです。',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);

    // Same key, same State: only the correction changes.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: UserTurnCard(
              key: const ValueKey('user-same'),
              text: '寿司を好きです。',
              correction: const UserCorrection(
                corrected: '寿司が好きです。',
                explanations: const ['が with 好き.'],
                hasMistakes: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('が with 好き.'), findsOneWidget);
  });
}
