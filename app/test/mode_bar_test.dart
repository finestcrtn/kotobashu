import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/features/chat/mode_bar.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('shows the active mode highlighted with all three segments',
      (tester) async {
    await tester.pumpWidget(wrap(ModeBar(mode: ChatMode.learn, onMode: (_) {})));
    expect(find.text('Free'), findsOneWidget);
    expect(find.text('Roleplay'), findsOneWidget);
    expect(find.text('Learn'), findsOneWidget);
  });

  testWidgets('tapping a segment reports that mode', (tester) async {
    ChatMode? chosen;
    await tester.pumpWidget(wrap(ModeBar(mode: ChatMode.free, onMode: (m) => chosen = m)));
    await tester.tap(find.text('Roleplay'));
    expect(chosen, ChatMode.roleplay);
    await tester.tap(find.text('Learn'));
    expect(chosen, ChatMode.learn);
    await tester.tap(find.text('Free'));
    expect(chosen, ChatMode.free);
  });
}