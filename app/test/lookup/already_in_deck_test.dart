// A word that is already in the deck must never show an "Add to deck" button.
// The lookup host used to compare a SrsCard? to `true`, so it always believed
// the word was new and kept offering an add action that could only fail.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/word_lookup_popup.dart';

import 'word_lookup_popup_test.dart' as popup_test;

void main() {
  test('the host detects an existing card with a null check', () {
    final src = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    expect(
      src,
      contains('findByExpression(result.primary.expression) != null'),
      reason: 'a SrsCard? compared to true is always false',
    );
    expect(
      src,
      isNot(contains('findByExpression(result.primary.expression) == true')),
    );
  });

  testWidgets('an in-deck word shows no add action', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WordLookupPopup(
            result: popup_test.furuiResult(),
            alreadyInDeck: true,
          ),
        ),
      ),
    );
    expect(find.text('Add to deck'), findsNothing);
    expect(find.text('In deck ✓'), findsOneWidget);
  });
}
