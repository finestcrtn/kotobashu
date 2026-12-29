// The Chats list: readable names and a pencil to rename each one.
//
// The list used to show raw session ids (`s1790540932843`), then `chat #N`.
// It now uses each chat's first message as its label — whether the user or the
// assistant sent it — and every row carries a pencil that renames it in place.
//
// The ids themselves are untouched — that is asserted in `chat_names_test.dart`
// (store level) and in `session_open_test.dart` (switching/deleting still work
// on the id). What is pinned HERE is what the list looks like and that the
// pencil is present and wired on every row.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    // Plain setUp runs outside the fake zone, so real file I/O is fine here.
    tmp = await Directory.systemTemp.createTemp('kotoba_names_ui_');
    final dir = Directory('${tmp.path}/sessions');
    await dir.create(recursive: true);
    // Ids are timestamp-shaped, so the list order is stable and 'main' first —
    // exactly like real data. Two sessions, so both rows are inside the lazy
    // list's viewport without needing a resized surface. One starts with a user
    // message, the other with an assistant message, so both name sources are
    // covered in the UI.
    await File('${dir.path}/main.json').writeAsString(
      jsonEncode({
        'id': 'main',
        'updatedAt': 1000 + 'main'.length,
        'turns': [
          {'role': 'user', 'text': '最初のメッセージ', 'ts': 1},
          {'role': 'assistant', 'text': 'こんにちは', 'raw': 'こんにちは', 'ts': 2},
        ],
      }),
    );
    await File('${dir.path}/s1790540932843.json').writeAsString(
      jsonEncode({
        'id': 's1790540932843',
        'updatedAt': 1000 + 's1790540932843'.length,
        'turns': [
          {'role': 'assistant', 'text': 'よろしく', 'raw': 'よろしく', 'ts': 1},
          {'role': 'user', 'text': 'やあ', 'ts': 2},
        ],
      }),
    );
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// Opens the drawer straight onto the chats page.
  Future<void> openChats(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ChatPage(storageRoot: tmp.path, bootLlm: false)),
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.forum_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('chats are listed by their first message, not raw ids', (
    tester,
  ) async {
    await openChats(tester);

    expect(find.text('最初のメッセージ'), findsOneWidget);
    expect(find.text('よろしく'), findsOneWidget);
    expect(find.textContaining('chat #'), findsNothing);
    // The old display: a timestamp id leaking into the UI.
    expect(find.text('s1790540932843'), findsNothing);
    expect(find.text('main'), findsNothing);
  });

  testWidgets('no raw session id appears anywhere in the list', (tester) async {
    await openChats(tester);

    for (final id in ['main', 's1790540932843']) {
      expect(find.text(id), findsNothing, reason: '$id leaked into the UI');
    }
  });

  testWidgets('every chat has a pencil and a delete button', (tester) async {
    await openChats(tester);

    // One rename affordance per row, and still the existing delete.
    expect(find.byTooltip('Rename chat'), findsNWidgets(2));
    expect(find.byTooltip('Delete chat'), findsNWidgets(2));
  });

  testWidgets('the pencil sits on the trailing side of the name', (
    tester,
  ) async {
    await openChats(tester);

    final name = tester.getTopLeft(find.text('最初のメッセージ'));
    final pencil = tester.getTopLeft(find.byTooltip('Rename chat').first);
    expect(
      pencil.dx,
      greaterThan(name.dx),
      reason: 'the pencil is to the right of the name, not before it',
    );
  });

  testWidgets('tapping the pencil turns the name into an editable field', (
    tester,
  ) async {
    await openChats(tester);

    await tester.tap(find.byTooltip('Rename chat').at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Edited IN PLACE: the row shows a field and the list stays open. A
    // route-based dialog was the wrong tool here — dismissing one over an open
    // Scaffold drawer closes that drawer (verified), ejecting the user from the
    // very list they are renaming in.
    final field = find.byKey(const ValueKey('rename-field-s1790540932843'));
    expect(field, findsOneWidget);
    // Pre-filled with the name currently shown, so the user edits rather than
    // retypes.
    expect(tester.widget<TextField>(field).controller?.text, 'よろしく');
    expect(find.byType(Drawer), findsOneWidget);
    // The edited row's pencil becomes a tick to save; the other keeps its
    // pencil.
    expect(find.byTooltip('Save name'), findsOneWidget);
    expect(find.byTooltip('Rename chat'), findsOneWidget);
  });

  testWidgets('only one chat is edited at a time', (tester) async {
    await openChats(tester);

    await tester.tap(find.byTooltip('Rename chat').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TextField), findsOneWidget);

    // Moving to another row moves the editor instead of opening a second one.
    // The edited row's pencil is now a tick, so exactly one pencil is left.
    expect(find.byTooltip('Rename chat'), findsOneWidget);
    await tester.tap(find.byTooltip('Rename chat').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TextField), findsOneWidget);
    expect(
      find.byKey(const ValueKey('rename-field-main')),
      findsNothing,
      reason: 'the first row is no longer being edited',
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('rename-field-s1790540932843')),
          )
          .controller
          ?.text,
      'よろしく',
      reason: 'the editor moved to the other row, and took its name with it',
    );
  });

  testWidgets('an edited row cannot be tapped away (it would lose the edit)', (
    tester,
  ) async {
    await openChats(tester);

    await tester.tap(find.byTooltip('Rename chat').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final tile = tester.widget<InkWell>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('rename-field-main')),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(tile.onTap, isNull);
    expect(
      find.byType(Drawer),
      findsOneWidget,
      reason: 'the drawer must not have been closed by that tap',
    );
  });

  testWidgets('opening another chat silently deletes zero-message chats', (
    tester,
  ) async {
    // The empty chat is the newest, so boot opens it as the current chat.
    await tester.runAsync(() async {
      final dir = Directory('${tmp.path}/sessions');
      await File('${dir.path}/sEmpty.json').writeAsString(
        jsonEncode({
          'id': 'sEmpty',
          'updatedAt': 9999,
          'turns': [],
        }),
      );
    });
    await openChats(tester);
    expect(find.text('Empty chat'), findsOneWidget);

    await tester.tap(find.text('最初のメッセージ'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      File('${tmp.path}/sessions/sEmpty.json').existsSync(),
      isFalse,
      reason: 'a zero-message chat is retired when another chat is opened',
    );
    expect(File('${tmp.path}/sessions/main.json').existsSync(), isTrue);
  });
}
