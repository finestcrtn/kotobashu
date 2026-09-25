import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/features/chat/mode_chooser.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('session-start chooser offers the three modes as plain buttons',
      (tester) async {
    await tester.pumpWidget(wrap(ModeChooser(onChoose: (_) {})));
    expect(find.text('Roleplay'), findsOneWidget);
    expect(find.text('Learn'), findsOneWidget);
    expect(find.text('Free chat'), findsOneWidget);
    // No preselection: there must be NO "selected/active" marker anywhere.
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('tapping a card reports that mode', (tester) async {
    ChatMode? chosen;
    await tester
        .pumpWidget(wrap(ModeChooser(onChoose: (m) => chosen = m)));
    await tester.tap(find.text('Learn'));
    expect(chosen, ChatMode.learn);
    await tester.tap(find.text('Roleplay'));
    expect(chosen, ChatMode.roleplay);
    await tester.tap(find.text('Free chat'));
    expect(chosen, ChatMode.free);
  });
}