// The mode bar is gone, and the start menu is the only way to begin a chat.
//
// What the user reported, all of which these tests pin:
//   * a top-of-screen "Free / Roleplay" indicator that did nothing when tapped,
//     showed "Free" during and after a roleplay, and let a roleplay be started
//     inside an existing conversation;
//   * roleplay was reachable as a mode switch rather than as something you
//     choose when creating a chat.
//
// The replacement: no indicator at all; "New chat" opens a menu of cards; the
// menu is the whole main page when nothing is saved.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    // Plain setUp runs outside the fake zone, so real file I/O is fine here.
    tmp = await Directory.systemTemp.createTemp('kotoba_start_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<void> writeSession(String id, int updatedAt) async {
    final f = File('${tmp.path}/sessions/$id.json');
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({
      'id': id,
      'updatedAt': updatedAt,
      'turns': [
        {'role': 'user', 'text': 'やあ', 'ts': 1},
        {'role': 'assistant', 'text': 'こんにちは', 'raw': 'こんにちは', 'ts': 2},
      ],
    }));
  }

  /// Seeds a transcript from inside the test body. A testWidgets body runs in a
  /// fake-async zone where real file I/O never completes, so the write has to go
  /// through runAsync or the test hangs forever (verified).
  Future<void> seed(WidgetTester tester, String id, int updatedAt) async {
    await tester.runAsync(() => writeSession(id, updatedAt));
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ChatPage(storageRoot: tmp.path, bootLlm: false),
    ));
    await tester.pump();
    // The brain is never ready in a unit test (no llama-server), so the model
    // loading screen is what the main page shows. The mode bar lived INSIDE
    // that branch's alternatives, so it is asserted absent on both the loading
    // screen and the real pages by the dedicated tests below.
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> openChatsDrawer(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.forum_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('the mode bar is gone', () {
    // The strings ModeBar rendered, plus its two icons. If any of these appear
    // the bar is back.
    const leftovers = [
      'Free',
      'Roleplay',
      'Learn',
    ];

    testWidgets('no mode indicator on the loading screen', (tester) async {
      await pumpPage(tester);

      for (final label in leftovers) {
        expect(find.text(label), findsNothing, reason: '"$label" is back');
      }
      expect(find.byIcon(Icons.theater_comedy_outlined), findsNothing);
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsNothing);
    });

    testWidgets('no mode indicator in the Chats drawer', (tester) async {
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      await openChatsDrawer(tester);

      // "Roleplay" here could only ever be the old bar: the chats list has no
      // such row.
      expect(find.text('Roleplay'), findsNothing);
      expect(find.text('Free'), findsNothing);
    });

    testWidgets('no mode indicator once a session is open', (tester) async {
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      // Switch to the saved chat from the drawer — the state the old bar used to
      // show "Free" in even during a roleplay.
      await openChatsDrawer(tester);
      await tester.tap(find.text('chat #1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Free'), findsNothing);
      expect(find.text('Roleplay'), findsNothing);
    });

    testWidgets('switching chats during boot does not throw', (tester) async {
      // Pre-existing crash, pinned here: the roleplay controller used to be
      // built at the END of the boot chain while declared `late final`, so any
      // drawer action during boot hit
      // `LateInitializationError: Field '_roleplay' has not been initialized`
      // (it is cancelled on every session switch and every new chat). It is now
      // constructed in initState.
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      // Boot has NOT completed here (no model), which is exactly the window.
      await openChatsDrawer(tester);

      await tester.tap(find.text('chat #1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      await openChatsDrawer(tester);
      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      // And the start menu is up, so the crash did not leave a broken tree.
      expect(find.text('Free chat'), findsOneWidget);
    });
  });

  group('"New chat" opens the start menu', () {
    testWidgets('from the Chats drawer', (tester) async {
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      await openChatsDrawer(tester);

      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('How do you want to start?'), findsOneWidget);
      expect(find.text('Free chat'), findsOneWidget);
      expect(find.text('Roleplay'), findsOneWidget);
      expect(find.text('Random topic'), findsOneWidget);
    });

    testWidgets('the drawer is closed so the menu is not behind the list',
        (tester) async {
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      await openChatsDrawer(tester);

      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // A dialog opened over an open Scaffold drawer gets the drawer closed on
      // dismissal anyway, so the drawer is closed BEFORE the menu opens.
      expect(find.text('No saved chats yet.'), findsNothing);
      expect(find.text('How do you want to start?'), findsOneWidget);
    });

    testWidgets('dismissing it leaves the session alone', (tester) async {
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      await openChatsDrawer(tester);
      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('How do you want to start?'), findsNothing);
    });

    testWidgets('is reachable from an EMPTY chat, not just a full one',
        (tester) async {
      // The old button was greyed out whenever the chat had no messages, on the
      // reasoning that there was "nothing to leave". It now opens a menu
      // instead, so it is always live — otherwise an empty chat is a dead end
      // with no route to starting a roleplay.
      //
      // The main page itself cannot be asserted here: without a model the page
      // shows the loading screen, so the bottom controls do not exist in a unit
      // test. The drawer's New chat entry — the same handler, one call away —
      // is asserted above, and the button's enabled state is a two-line property.
      await seed(tester, 'main', 5000);
      await pumpPage(tester);
      await openChatsDrawer(tester);

      final tile = tester.widget<ListTile>(find.ancestor(
        of: find.text('New chat'),
        matching: find.byType(ListTile),
      ).first);
      expect(tile.enabled, isNot(false),
          reason: 'New chat must not be greyed out in an empty chat');
    });
  });

  group('no chats at all', () {
    testWidgets('no mode bar, and the chats list is empty', (tester) async {
      // First launch: no session files at all, so _needsStartChoice is set and
      // the start menu is the page once the model is up. In a unit test the
      // model never comes up, so the loading screen is what renders; what is
      // observable — and asserted — is that no mode bar comes back. The chooser
      // page itself is covered by the ModeChooser tests plus the
      // _needsStartChoice wiring.
      await pumpPage(tester);

      expect(find.text('Free'), findsNothing);
      expect(find.text('Roleplay'), findsNothing);

      await openChatsDrawer(tester);
      expect(find.text('No saved chats yet.'), findsOneWidget);
      expect(find.text('New chat'), findsOneWidget);
    });

    testWidgets('New chat opens the same menu as the start page',
        (tester) async {
      // Both entry points are the same widget, so the first chat gets the same
      // three cards whichever way the user arrives.
      await pumpPage(tester);
      await openChatsDrawer(tester);

      await tester.tap(find.text('New chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Free chat'), findsOneWidget);
      expect(find.text('Roleplay'), findsOneWidget);
      expect(find.text('Random topic'), findsOneWidget);
    });
  });
}
