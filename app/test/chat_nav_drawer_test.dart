// Main-page navigation chrome (Phase 13 UI pass), asserted against the REAL
// ChatPage so a layout regression actually fails here:
//
//   * one hamburger opens a LEFT drawer holding Cards / Mistakes / Chats
//     (labelled); the app bar no longer carries those three icons
//   * Chats is a left sidebar (not the old bottom sheet) with "New chat" and
//     "Clear all chats", plus a back chevron
//
// Scope note: the bottom controls (talk / type / new chat), the centred
// "Tap to see messages" hint and the replay button only exist once the brain has
// booted AND the session has messages — on a fresh page ChatPage shows the
// model-loading screen instead, and booting a real LLM is not something a unit
// test should do. Those three changes are covered by the build + review, not
// here. Also note `pumpAndSettle` cannot be used: the loading spinner animates
// forever, so every wait is an explicit pump.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    // A temp data root: ChatPage boots against the real XDG dir by default, and
    // boot now OPENS the latest saved session — so a hermetic root keeps these
    // chrome assertions independent of whatever the user has been chatting
    // about, and keeps the test from writing to it.
    tmp = await Directory.systemTemp.createTemp('kotoba_drawer_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ChatPage(storageRoot: tmp.path, bootLlm: false)),
    );
    await tester.pump();
  }

  /// Opens the drawer and waits out its slide-in without pumpAndSettle.
  Future<void> openDrawer(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('left rail is always visible: hamburger + the three icons', (
    tester,
  ) async {
    await pumpPage(tester);

    // The minimized rail: everything reachable WITHOUT opening anything.
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
    expect(find.byIcon(Icons.style_rounded), findsOneWidget);
    expect(find.byIcon(Icons.spellcheck_rounded), findsOneWidget);
    expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
    // A narrow vertical strip, not a row inside the app bar.
    expect(
      tester.getSize(find.byKey(const ValueKey('left-rail'))).width,
      lessThan(80),
    );
    // The old top-left history button is still gone.
    expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
  });

  testWidgets('rail icons act directly without opening the drawer first', (
    tester,
  ) async {
    await pumpPage(tester);
    // Tapping "Chats" on the rail opens the drawer already on the chats page.
    await tester.tap(find.byIcon(Icons.forum_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('New chat'), findsOneWidget);
    // Chats only. "Reset everything" is deliberately NOT here: the same
    // destructive action sitting in two places meant someone could clear their
    // review schedule by accident from a chat list.
    expect(find.text('Clear all chats'), findsOneWidget);
    expect(
      find.text('Reset everything'),
      findsNothing,
      reason: 'the full reset belongs in the settings menu, not a chat list',
    );
  });

  testWidgets('drawer lists Cards, Mistakes and Chats with labels', (
    tester,
  ) async {
    await pumpPage(tester);
    await openDrawer(tester);

    expect(find.text('Cards'), findsOneWidget);
    expect(find.text('Mistakes'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
  });

  testWidgets('drawer can hide the rail and exposes mute inside the drawer', (
    tester,
  ) async {
    await pumpPage(tester);
    await openDrawer(tester);

    expect(find.byKey(const ValueKey('drawer-mute-toggle')), findsOneWidget);
    final mute = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('drawer-mute-toggle')),
    );
    final hide = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('hide-navigation-rail-toggle')),
    );
    expect(mute.subtitle, isNull);
    expect(hide.subtitle, isNull);
    expect((mute.title as Text).data, 'Mute voice lines');
    expect((hide.title as Text).data, 'Hide this panel');
    expect((mute.title as Text).maxLines, 1);
    expect((hide.title as Text).maxLines, 1);
    expect(tester.getSize(find.text('Mute voice lines')).height, lessThan(24));
    expect(tester.getSize(find.text('Hide this panel')).height, lessThan(24));
    expect(find.byKey(const ValueKey('left-rail')), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('hide-navigation-rail-toggle')),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('hide-navigation-rail-toggle')),
        matching: find.byType(Checkbox),
      ),
    );
    await tester.pump();
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('hide-navigation-rail-toggle')),
          )
          .value,
      isTrue,
    );
    // Close the overlay before asserting the page beneath it has reclaimed the
    // width; the drawer intentionally keeps the previous route mounted while
    // it animates over the page.
    await tester.tapAt(const Offset(700, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('left-rail')), findsNothing);
    expect(
      find.byKey(const ValueKey('show-navigation-drawer')),
      findsOneWidget,
    );
  });

  testWidgets('drawer is a left sidebar ~25% wide, not a bottom sheet', (
    tester,
  ) async {
    await pumpPage(tester);
    await openDrawer(tester);
    final logicalWidth =
        tester.binding.window.physicalSize.width /
        tester.binding.window.devicePixelRatio;
    final drawer = tester.widget<Drawer>(find.byType(Drawer));
    expect(drawer.width, closeTo((logicalWidth * 0.25).clamp(220.0, 320.0), 1));
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('Chats page in the sidebar has New chat + Clear all chats', (
    tester,
  ) async {
    await pumpPage(tester);
    await openDrawer(tester);

    await tester.tap(find.text('Chats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('New chat'), findsOneWidget);
    // Chats only. "Reset everything" is deliberately NOT here: the same
    // destructive action sitting in two places meant someone could clear their
    // review schedule by accident from a chat list.
    expect(find.text('Clear all chats'), findsOneWidget);
    expect(
      find.text('Reset everything'),
      findsNothing,
      reason: 'the full reset belongs in the settings menu, not a chat list',
    );
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    // The nav labels are gone on this page.
    expect(find.text('Cards'), findsNothing);
  });

  testWidgets('chat names and helper text stay horizontal in a narrow drawer', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      final dir = Directory('${tmp.path}/sessions');
      await dir.create(recursive: true);
      await File('${dir.path}/main.json').writeAsString(
        jsonEncode({
          'id': 'main',
          'updatedAt': 1,
          'turns': [
            {'role': 'user', 'text': 'やあ', 'ts': 1},
            {'role': 'assistant', 'text': 'こんにちは', 'ts': 2},
          ],
        }),
      );
    });
    await pumpPage(tester);
    await openDrawer(tester);
    await tester.tap(find.text('Chats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final helper = find.text('Current chat');
    expect(helper, findsOneWidget);
    final size = tester.getSize(helper);
    // A readable single line, not a vertical column of one letter per line.
    expect(size.height, lessThan(24));
    expect(size.width, greaterThan(40));
    expect(find.text('chat #1'), findsOneWidget);
    final nameSize = tester.getSize(find.text('chat #1'));
    expect(nameSize.height, lessThan(28));
  });

  testWidgets('back chevron returns from Chats to the nav list', (
    tester,
  ) async {
    await pumpPage(tester);
    await openDrawer(tester);
    await tester.tap(find.text('Chats'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cards'), findsOneWidget);
    expect(find.text('New chat'), findsNothing);
  });
}
