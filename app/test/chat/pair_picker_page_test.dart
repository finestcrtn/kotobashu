import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/chat/pair_picker_page.dart';

void main() {
  testWidgets('any of the 31 languages can be picked, no custom pair UI',
      (tester) async {
    LanguagePair? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: PairPickerPage(
          current: const LanguagePair(target: 'ja', native_: 'en'),
          onSelected: (p) => selected = p,
        ),
      ),
    );
    expect(find.text('Language pair'), findsOneWidget);
    expect(find.textContaining('Custom language pairs'), findsNothing);
    expect(find.textContaining('Create custom pair'), findsNothing);
    expect(find.textContaining('Every combination works'), findsOneWidget);

    // Pick a brand-new pair that never shipped: English -> Ukrainian.
    await tester.tap(find.text('I am learning'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Ukrainian');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ukrainian').last);
    await tester.pumpAndSettle();
    expect(selected, const LanguagePair(target: 'uk', native_: 'en'));

    // Native side also offers every language; pick Russian.
    await tester.tap(find.text('I speak'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Russian');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Russian').last);
    await tester.pumpAndSettle();
    expect(selected, const LanguagePair(target: 'uk', native_: 'ru'));
  });

  test('language picker order puts legacy pairs first, EN native, JA target',
      () {
    final speak = LanguagePair.pickerOrder(learning: false);
    final learn = LanguagePair.pickerOrder(learning: true);
    expect(speak.first, 'en');
    expect(learn.first, 'ja');
    expect(speak.take(9), ['en', 'ru', 'ja', 'de', 'es', 'fr', 'it', 'ko', 'pt']);
    expect(learn.take(9), ['ja', 'en', 'ru', 'de', 'es', 'fr', 'it', 'ko', 'pt']);
    expect(speak.length, 31);
    expect(speak.toSet().length, 31);
    // Rest after legacy group is not alphabetical: Hindi/Arabic/Turkish first.
    expect(speak.sublist(9, 12), ['hi', 'ar', 'tr']);
  });
}
