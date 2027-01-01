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
}
