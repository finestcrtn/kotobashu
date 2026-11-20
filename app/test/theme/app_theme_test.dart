import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';

void main() {
  group('online translations setting', () {
    test('is off by default and notifies listeners when changed', () {
      OnlineTranslationsController.setFromConfig(null);
      expect(OnlineTranslationsController.enabled.value, isFalse);
      var changes = 0;
      void listener() => changes++;
      OnlineTranslationsController.enabled.addListener(listener);
      OnlineTranslationsController.setFromConfig(true);
      expect(OnlineTranslationsController.enabled.value, isTrue);
      expect(changes, 1);
      OnlineTranslationsController.setFromConfig('nonsense');
      expect(OnlineTranslationsController.enabled.value, isFalse);
      OnlineTranslationsController.enabled.removeListener(listener);
    });
  });

  group('word lookup source setting', () {
    test('is Google by default and notifies listeners when changed', () {
      WordLookupSourceController.setFromConfig(null);
      expect(WordLookupSourceController.source.value, 'google');
      var changes = 0;
      void listener() => changes++;
      WordLookupSourceController.source.addListener(listener);
      WordLookupSourceController.setFromConfig('llm');
      expect(WordLookupSourceController.source.value, 'llm');
      expect(changes, 1);
      WordLookupSourceController.setFromConfig('nonsense');
      expect(WordLookupSourceController.source.value, 'google');
      WordLookupSourceController.source.removeListener(listener);
    });
  });

  group('Kotobashu theme system', () {
    test('the default palette uses the documented indigo colors', () {
      expect(AppColors.canvas, const Color(0xFFF5F5FA));
      expect(AppColors.surface, Colors.white);
      expect(AppColors.primary, const Color(0xFF4A4E9E));
      expect(AppColors.secondary, const Color(0xFF7A5B8C));
      expect(AppColors.error, const Color(0xFFB33A4A));
      expect(AppDarkColors.canvas, const Color(0xFF171822));
      expect(AppTheme.lightColorScheme.primary, AppColors.primary);
      expect(AppTheme.darkColorScheme.primary, AppDarkColors.primary);
      expect(AppTheme.darkColorScheme.onSurface, AppDarkColors.ink);
      expect(AppRadii.control, 14);
      expect(AppSpacing.md, 16);
    });

    test('offers many distinct themes with light and dark variants', () {
      expect(kThemePresets.length, greaterThanOrEqualTo(6));
      final ids = kThemePresets.map((p) => p.id).toSet();
      expect(ids.length, kThemePresets.length, reason: 'ids must be unique');
      for (final preset in kThemePresets) {
        expect(preset.label, isNotEmpty);
        expect(preset.description, isNotEmpty);
        expect(preset.light.primary, isNot(preset.dark.primary));
        // Tool accents must differ from each other within a palette.
        final accents = <Color>{
          preset.light.hint,
          preset.light.translate,
          preset.light.suggest,
          preset.light.replay,
        };
        expect(
          accents.length,
          4,
          reason: '${preset.id} tool accents must differ',
        );
      }
    });

    test('theme selection is read from and persisted to config values', () {
      expect(AppThemeController.fromConfig('dark'), ThemeMode.dark);
      expect(AppThemeController.fromConfig('light'), ThemeMode.light);
      expect(AppThemeController.fromConfig(null), ThemeMode.light);
      expect(AppThemeController.presetFromConfig('plum').id, 'plum');
      expect(AppThemeController.presetFromConfig('missing').id, 'indigo');
      expect(AppThemeController.preset.value.id, 'indigo');
    });

    test('every palette keeps key text pairs readable', () {
      for (final preset in kThemePresets) {
        for (final palette in [preset.light, preset.dark]) {
          expect(
            _contrast(palette.primary, palette.onAccent),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.id} primary/onAccent',
          );
          expect(
            _contrast(palette.ink, palette.canvas),
            greaterThanOrEqualTo(4.5),
            reason: '${preset.id} ink/canvas',
          );
        }
      }
    });

    test('tool colors are exposed as a theme extension', () {
      for (final preset in kThemePresets) {
        final semantics = AppSemanticColors.fromPalette(
          preset.light,
          Brightness.light,
        );
        expect(semantics.hint, preset.light.hint);
        expect(semantics.translate, preset.light.translate);
        expect(semantics.suggest, preset.light.suggest);
        expect(semantics.replay, preset.light.replay);
      }
    });
  });

  testWidgets('motion tokens respect reduced-motion preference', (
    tester,
  ) async {
    var resolved = AppMotion.transition;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (context) {
            resolved = AppMotion.durationFor(context, AppMotion.transition);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(resolved, Duration.zero);
  });

  testWidgets('preset and mode changes rebuild the whole MaterialApp', (
    tester,
  ) async {
    var brightness = Brightness.light;
    var primary = Colors.transparent;
    AppThemeController.setFromConfig('light', 'indigo');
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: Listenable.merge([
          AppThemeController.themeMode,
          AppThemeController.preset,
        ]),
        builder: (context, _) {
          final preset = AppThemeController.preset.value;
          final mode = AppThemeController.themeMode.value;
          final light = AppTheme.themeFor(preset, ThemeMode.light);
          final dark = AppTheme.themeFor(preset, ThemeMode.dark);
          return MaterialApp(
            theme: light,
            darkTheme: dark,
            themeMode: mode,
            home: Builder(
              builder: (context) {
                brightness = Theme.of(context).brightness;
                primary = Theme.of(context).colorScheme.primary;
                return const SizedBox.shrink();
              },
            ),
          );
        },
      ),
    );
    expect(brightness, Brightness.light);
    final sagePrimary = primary;

    AppThemeController.preset.value = AppThemeController.presetFromConfig(
      'plum',
    );
    await tester.pumpAndSettle();
    expect(
      primary,
      isNot(sagePrimary),
      reason: 'preset change must recolor app',
    );

    AppThemeController.setFromConfig('dark', 'plum');
    await tester.pumpAndSettle();
    expect(brightness, Brightness.dark);

    AppThemeController.setFromConfig('light', 'sage');
    await tester.pumpAndSettle();
  });
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  final lighter = a > b ? a : b;
  final darker = a > b ? b : a;
  return (lighter + 0.05) / (darker + 0.05);
}
