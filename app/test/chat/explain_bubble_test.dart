// The explain result has only two states: shown in a bounded, scrollable card,
// or completely gone. There is no close button and no one-line "minimized"
// placeholder — hiding it must leave the UI exactly as before the tap, while
// keeping the cached result so showing it again is instant.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/explain_bubble.dart';

void main() {
  const breakdown = 'Zeig - imperative of zeigen\nSkeleton: Verb + Object';

  Widget wrap({required bool minimized, required VoidCallback toggle}) {
    return MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ExplainBubble(
            text: breakdown,
            minimized: minimized,
            onToggleMinimize: toggle,
          ),
        ),
      ),
    );
  }

  testWidgets('a visible bubble shows the breakdown in a scrollable body', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(minimized: false, toggle: () {}));
    expect(find.text(breakdown), findsOneWidget);
    expect(find.text('Explanation'), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    // There is NO close button: a hidden bubble must come back without a
    // second LLM call, so removing the result is not an available action.
    expect(find.byIcon(Icons.close), findsNothing);
    final scroll = tester.widget<SingleChildScrollView>(
      find.descendant(
        of: find.byType(ExplainBubble),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    expect(scroll, isNotNull);
  });

  testWidgets('the body cannot grow past its maximum height', (tester) async {
    await tester.pumpWidget(wrap(minimized: false, toggle: () {}));
    final constrained = tester.widget<ConstrainedBox>(
      find.byWidgetPredicate(
        (w) =>
            w is ConstrainedBox &&
            w.constraints.maxHeight == kExplainMaxBodyHeight,
      ),
    );
    expect(constrained.constraints.minHeight, greaterThan(0));
  });

  testWidgets('a hidden bubble leaves no header, text or icon behind', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(minimized: true, toggle: () {}));
    expect(find.text(breakdown), findsNothing);
    expect(find.text('Explanation'), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsNothing);
    expect(find.byType(ExplainBubble), findsOneWidget);
  });

  testWidgets('the header collapse icon hides the bubble', (tester) async {
    var toggles = 0;
    await tester.pumpWidget(wrap(minimized: false, toggle: () => toggles++));
    await tester.tap(find.byIcon(Icons.expand_less));
    expect(toggles, 1);
  });
}
