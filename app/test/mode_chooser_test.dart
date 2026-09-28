// The start menu: how a chat begins.
//
// Replaces the top-of-screen mode bar. A mode is no longer a switchable state
// shown by an indicator — it is simply how a chat was started, and the only way
// to pick one is when creating the chat. The menu therefore appears in exactly
// two places, with the same widget and the same options: as the whole main page
// when nothing is saved, and as a centred overlay when "New chat" is tapped.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/features/chat/mode_chooser.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  group('the offered options', () {
    test('are free chat, roleplay and random topic', () {
      expect(kStartOptions.map((o) => o.mode),
          [ChatMode.free, ChatMode.roleplay, ChatMode.topic]);
    });

    test('each carries an icon, a title and a description', () {
      for (final o in kStartOptions) {
        expect(o.title, isNotEmpty, reason: '${o.mode} has no title');
        expect(o.description, isNotEmpty, reason: '${o.mode} has no blurb');
        expect(o.icon, isNotNull);
      }
    });

    test('a new mode is added by adding ONE entry to the list', () {
      // The list is the extension point: a mode is a single StartOption here,
      // with no change to the widget.
      final extended = [
        ...kStartOptions,
        const StartOption(
          mode: ChatMode.learn,
          icon: Icons.school_outlined,
          title: 'Drill',
          description: 'Practice your weak points.',
        ),
      ];
      expect(extended.length, 4);
      expect(extended.last.mode, ChatMode.learn);
    });
  });

  group('ModeChooser', () {
    testWidgets('renders a card per option with its title and description',
        (tester) async {
      await tester.pumpWidget(wrap(ModeChooser(onChoose: (_) {})));

      expect(find.text('Free chat'), findsOneWidget);
      expect(find.text('Roleplay'), findsOneWidget);
      expect(find.text('Random topic'), findsOneWidget);
      expect(find.textContaining('Start an empty conversation'), findsOneWidget);
      expect(find.textContaining('The app sets the scene'), findsOneWidget);
      expect(find.textContaining('open question out of the blue'),
          findsOneWidget);
      // The old copy promised automatic mode detection, which does not exist
      // (`detectMode` always returns null).
      expect(find.textContaining('or just say it'), findsNothing);
    });

    testWidgets('tapping a card reports that mode', (tester) async {
      final chosen = <ChatMode>[];
      await tester.pumpWidget(wrap(ModeChooser(onChoose: chosen.add)));

      await tester.tap(find.text('Random topic'));
      await tester.pump();
      await tester.tap(find.text('Roleplay'));
      await tester.pump();
      await tester.tap(find.text('Free chat'));
      await tester.pump();

      expect(chosen, [ChatMode.topic, ChatMode.roleplay, ChatMode.free]);
    });

    testWidgets('no option looks pre-selected', (tester) async {
      // A mode is not a toggle: there is no "current mode" here to mark.
      await tester.pumpWidget(wrap(ModeChooser(onChoose: (_) {})));
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    });

    testWidgets('an extra option gets its own card automatically',
        (tester) async {
      // Proves the list really is the extension point, at the widget level.
      await tester.pumpWidget(wrap(ModeChooser(
        onChoose: (_) {},
        options: [
          ...kStartOptions,
          const StartOption(
            mode: ChatMode.learn,
            icon: Icons.school_outlined,
            title: 'Drill',
            description: 'Practice your weak points.',
          ),
        ],
      )));

      expect(find.text('Drill'), findsOneWidget);
      expect(find.textContaining('Practice your weak points'), findsOneWidget);
    });
  });

  group('showModeChooser', () {
    Future<ChatMode?> open(WidgetTester tester) async {
      ChatMode? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showModeChooser(context),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return result;
    }

    testWidgets('shows the cards centred as an overlay', (tester) async {
      await open(tester);

      expect(find.text('How do you want to start?'), findsOneWidget);
      expect(find.text('Free chat'), findsOneWidget);
      expect(find.text('Roleplay'), findsOneWidget);
      expect(find.text('Random topic'), findsOneWidget);
    });

    testWidgets('returns the chosen mode', (tester) async {
      ChatMode? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showModeChooser(context),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Roleplay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(result, ChatMode.roleplay);
      expect(find.text('How do you want to start?'), findsNothing);
    });

    testWidgets('dismissing returns null, so the current chat is untouched',
        (tester) async {
      ChatMode? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showModeChooser(context),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Tap the scrim, well away from the cards.
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(result, isNull);
      expect(find.text('How do you want to start?'), findsNothing);
    });
  });
}
