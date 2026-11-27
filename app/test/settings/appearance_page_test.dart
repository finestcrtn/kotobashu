import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';
import 'package:kotoba/src/features/chat/appearance_settings_page.dart';

void main() {
  testWidgets('appearance page lists themes and reports selection', (
    tester,
  ) async {
    ThemePreset? chosenPreset;
    ThemeMode? chosenMode;

    await tester.pumpWidget(
      MaterialApp(
        home: AppearanceSettingsPage(
          preset: kThemePresets.first,
          mode: ThemeMode.light,
          onPresetChanged: (preset) => chosenPreset = preset,
          onModeChanged: (mode) => chosenMode = mode,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Color theme'), findsOneWidget);
    expect(find.text(kThemePresets.first.label), findsOneWidget);

    final plum = kThemePresets.firstWhere((p) => p.id == 'plum');
    await tester.scrollUntilVisible(
      find.text(plum.label),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text(plum.label));
    await tester.pumpAndSettle();
    expect(chosenPreset?.id, 'plum');

    // Brightness is the first section now, so scroll back up to reach it
    // after selecting a preset further down the list.
    await tester.scrollUntilVisible(
      find.text('Dark'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(chosenMode, ThemeMode.dark);
  });

  testWidgets('tool preview uses the selected palette accents', (tester) async {
    final plum = kThemePresets.firstWhere((p) => p.id == 'plum');
    await tester.pumpWidget(
      MaterialApp(
        home: AppearanceSettingsPage(
          preset: plum,
          mode: ThemeMode.light,
          onPresetChanged: (_) {},
          onModeChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Tool colors'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final hintText = tester.widget<Text>(find.text('Hint'));
    expect(hintText.style?.color, plum.light.hint);
    final translateText = tester.widget<Text>(find.text('Translate'));
    expect(translateText.style?.color, plum.light.translate);
  });

  testWidgets('theme presets expose their tool colors as a theme extension', (
    tester,
  ) async {
    final plum = kThemePresets.firstWhere((p) => p.id == 'plum');
    Color? translate;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.themeFor(plum, ThemeMode.light),
        home: Builder(
          builder: (context) {
            translate = Theme.of(context)
                .extension<AppSemanticColors>()!
                .translate;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(translate, plum.light.translate);
  });
}
