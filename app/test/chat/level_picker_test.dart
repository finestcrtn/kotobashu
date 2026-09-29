// The level picker: five options, the right one preselected, and the choice
// reaches the host AND is visible on screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/level_prompt.dart';
import 'package:kotoba/src/features/chat/level_picker_page.dart';

const _levels = [
  LevelInfo(1, 'For starters', 'knows no Japanese'),
  LevelInfo(2, 'Beginner', 'a few greetings'),
  LevelInfo(3, 'Intermediate', 'simple sentences'),
  LevelInfo(4, 'Advanced', 'everyday conversation'),
  LevelInfo(5, 'Fluent', 'complicated things'),
];

void main() {
  Widget wrap({
    int level = 1,
    List<LevelInfo> levels = _levels,
    void Function(int)? onLevel,
  }) =>
      MaterialApp(
        home: LevelPickerPage(
          level: level,
          levels: levels,
          onLevelChanged: onLevel ?? (_) {},
        ),
      );

  void tallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('lists all five levels with their names', (tester) async {
    tallSurface(tester);
    await tester.pumpWidget(wrap());

    for (final l in _levels) {
      expect(find.text('${l.level}. ${l.name}'), findsOneWidget,
          reason: 'level ${l.level} missing');
    }
  });

  testWidgets('shows the sentence each level would inject', (tester) async {
    // The setting is otherwise unreadable: "Level 3" says nothing about what
    // choosing it does, and this is the only place the text is visible before
    // it is sent.
    tallSurface(tester);
    await tester.pumpWidget(wrap());
    for (final l in _levels) {
      expect(find.text(l.text), findsOneWidget);
    }
  });

  testWidgets('labels are short enough for a settings list', (tester) async {
    // A whole sentence as the label makes the level unreadable at a glance; the
    // detail belongs in the body text shown underneath, not in the name.
    tallSurface(tester);
    await tester.pumpWidget(wrap());
    for (final l in _levels) {
      expect(l.name.length, lessThanOrEqualTo(16),
          reason: '"${l.name}" is too long to scan in a list');
      expect(l.name, isNot(contains('.')),
          reason: 'a label is a name, not a sentence: "${l.name}"');
    }
  });

  testWidgets('preselects the level it was given', (tester) async {
    tallSurface(tester);
    await tester.pumpWidget(wrap(level: 4));

    // RadioListTile.groupValue is deprecated in favour of a RadioGroup ancestor,
    // so the selection is read from the group rather than from each tile. That
    // is also the honest thing to assert: the tiles share ONE selection.
    final group = tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>));
    expect(group.groupValue, 4);
  });

  testWidgets('clamps an out-of-range starting level', (tester) async {
    tallSurface(tester);
    await tester.pumpWidget(wrap(level: 99));
    expect(
        tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue,
        5,
        reason: 'a config written by a future version must still show something');
  });

  testWidgets('tapping reports the level and the row updates', (tester) async {
    tallSurface(tester);
    final seen = <int>[];
    await tester.pumpWidget(wrap(onLevel: seen.add));

    await tester.tap(find.byKey(const ValueKey('level-3')));
    await tester.pumpAndSettle();
    expect(seen, [3]);

    // The page owns its own state, because a pushed route is built once and is
    // not rebuilt by the parent's setState. Asserting the callback fired is not
    // enough: the original dead-settings bug fired the callback and rendered
    // the old value anyway.
    expect(
        tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue,
        3);
  });

  testWidgets('tapping the selected level reports nothing', (tester) async {
    tallSurface(tester);
    final seen = <int>[];
    await tester.pumpWidget(wrap(level: 2, onLevel: seen.add));

    await tester.tap(find.byKey(const ValueKey('level-2')));
    await tester.pumpAndSettle();
    expect(seen, isEmpty, reason: 'no change, so no write and no toast');
  });

  testWidgets('an empty level list explains itself instead of showing a blank',
      (tester) async {
    // A broken asset must be visible. An empty list with no message reads as a
    // page that failed to load.
    await tester.pumpWidget(wrap(levels: const []));
    expect(find.textContaining('assets/levels.json'), findsOneWidget);
    expect(find.byType(RadioGroup<int>), findsNothing);
  });
}
