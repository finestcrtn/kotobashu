// The global sub-app selector switches the whole app mode without rebooting
// the main Chat page, and TextTutor stays mounted beside it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_page.dart';
import 'package:kotoba/src/features/shell/app_shell.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('app_shell_test'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('top selector switches Chat and TextTutor, keeping both alive', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: AppShell(storageRoot: tmp.path, chatBootLlm: false)),
    );
    // First frame builds ChatPage and schedules the service hand-off; a few
    // explicit pumps let the post-frame callback build TextTutor and its sync
    // boot settle (ChatPage's spinner would defeat pumpAndSettle).
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const ValueKey('shell-tab-chat')), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-tab-texttutor')), findsOneWidget);
    expect(find.byType(ChatPage), findsOneWidget);
    // TextTutor is mounted already, just offstage in the IndexedStack.
    expect(find.byType(TextTutorPage, skipOffstage: false), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('shell-tab-texttutor')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TextTutorPage), findsOneWidget);
    expect(find.text('What do you want to read?'), findsOneWidget);
    expect(
      find.byType(ChatPage, skipOffstage: false),
      findsOneWidget,
      reason: 'Chat stays mounted behind the IndexedStack',
    );

    await tester.tap(find.byKey(const ValueKey('shell-tab-chat')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byType(TextTutorPage, skipOffstage: false), findsOneWidget);
  });
}
