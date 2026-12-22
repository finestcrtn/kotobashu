// The global sub-app selector switches the whole app mode without rebooting
// the main Chat page, and TextTutor stays mounted beside it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_page.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_page.dart';
import 'package:kotoba/src/features/shell/app_shell.dart';
import 'package:kotoba/src/features/chat/settings_entries_page.dart';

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
    expect(find.text('What do you want to learn with?'), findsOneWidget);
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

  testWidgets(
    'selector minimizes to active icon, expands, and hides under overlays',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: AppShell(storageRoot: tmp.path, chatBootLlm: false)),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const ValueKey('shell-tab-chat')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shell-switcher-minimize')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('shell-switcher-minimize')));
      await tester.pump();
      expect(find.byKey(const ValueKey('shell-tab-chat')), findsNothing);
      expect(
        find.byKey(const ValueKey('shell-switcher-expand')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('shell-switcher-expand')));
      await tester.pump();
      expect(find.byKey(const ValueKey('shell-tab-chat')), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-tab-texttutor')), findsOneWidget);

      // Chat settings popup hides the switcher so it cannot cover it.
      await tester.tap(find.byTooltip('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('shell-tab-chat')), findsNothing);

      await tester.tapAt(const Offset(200, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('shell-tab-chat')), findsOneWidget);

      // TextTutor sessions overlay hides it too.
      await tester.tap(find.byKey(const ValueKey('shell-tab-texttutor')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(
        find.byKey(const ValueKey('text-tutor-sessions-button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('shell-tab-texttutor')), findsNothing);

      // Tapping the scrim closes the overlay and brings the switcher back.
      await tester.tapAt(const Offset(500, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('shell-tab-texttutor')), findsOneWidget);
    },
  );

  testWidgets('TextTutor settings opens the global settings page', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: AppShell(storageRoot: tmp.path, chatBootLlm: false)),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('shell-tab-texttutor')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('text-tutor-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('text-tutor-global-settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SettingsEntriesPage), findsOneWidget);
    expect(find.text('Dark theme'), findsOneWidget);
    expect(find.text('Online translations'), findsOneWidget);
    // Speak-only rows must not appear in the global page.
    expect(find.textContaining('Personality:'), findsNothing);
  });

  testWidgets(
    'top selector switches to CustomDrill and keeps all miniapps alive',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: AppShell(storageRoot: tmp.path, chatBootLlm: false)),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.byKey(const ValueKey('shell-tab-customdrill')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('shell-tab-customdrill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(CustomDrillPage), findsOneWidget);
      expect(find.byType(ChatPage, skipOffstage: false), findsOneWidget);
      expect(find.byType(TextTutorPage, skipOffstage: false), findsOneWidget);

      // The floating switcher also has the third tab and stays functional.
      await tester.tap(find.byKey(const ValueKey('shell-tab-chat')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ChatPage), findsOneWidget);
    },
  );

  testWidgets('three-tab switcher fits a phone-width screen with side margins', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(home: AppShell(storageRoot: tmp.path, chatBootLlm: false)),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final switcher = find.byKey(const ValueKey('shell-switcher'));
    expect(switcher, findsOneWidget);
    final width = tester.getSize(switcher).width;
    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    // Enough space on each side for the side-top buttons (settings / sessions).
    expect(width, lessThanOrEqualTo(screenWidth - 96));
    expect(find.byKey(const ValueKey('shell-tab-customdrill')), findsOneWidget);
  });
}
