// Buttons should read as actions, not as full-window banners, and the dense
// selection screens should fit more choices on one screen. These are the two
// global levers; the call-site wrappers are pinned too so nobody quietly
// reintroduces `SizedBox(width: double.infinity, child: Button(...))`.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  test('the width cap is applied to every button family', () {
    final theme = File('lib/src/core/theme/app_theme.dart').readAsStringSync();
    expect(theme, contains('const double kButtonMaxWidth = 360'));
    expect(
      theme.split('maximumSize: const Size(kButtonMaxWidth, double.infinity)'),
      hasLength(4), // one declaration + three button themes
    );
    expect(theme, contains('class WideAction extends StatelessWidget'));
    expect(theme, contains('constraints: const BoxConstraints(maxWidth: kButtonMaxWidth)'));
  });

  test('tiles are compact but their text style is untouched', () {
    final theme = File('lib/src/core/theme/app_theme.dart').readAsStringSync();
    expect(theme, contains('visualDensity: VisualDensity.compact'));
    expect(theme, contains('textStyle: text.labelLarge'));
    expect(theme, contains('fontSize: 14'));
  });

  testWidgets('WideAction caps a button inside a stretched column', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WideAction(
                  height: 44,
                  child: FilledButton(
                    onPressed: () {},
                    child: const Text('Continue'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final button = tester.getSize(find.byType(FilledButton));
    expect(button.width, kButtonMaxWidth);
    expect(button.height, 44);
  });

  testWidgets('list tiles are shorter than the Material defaults', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.themeFor(
          AppThemeController.preset.value,
          ThemeMode.light,
        ),
        home: Scaffold(
          body: Column(
            children: [
              ListTile(title: Text('Local speech')),
              ListTile(title: Text('Online speech'), subtitle: Text('Internet')),
            ],
          ),
        ),
      ),
    );
    final tiles = find.byType(ListTile);
    expect(tester.getSize(tiles.at(0)).height, lessThan(56));
    expect(tester.getSize(tiles.at(1)).height, lessThan(72));
  });

  test('the wide-button call sites use the wrapper', () {
    for (final path in [
      'lib/src/features/onboarding/onboarding_page.dart',
      'lib/src/features/srs/deck_page.dart',
      'lib/src/features/srs/study_page.dart',
      'lib/src/features/srs/card_editor_page.dart',
      'lib/src/features/lookup/word_lookup_popup.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('WideAction('), reason: path);
    }
    final onboarding =
        File('lib/src/features/onboarding/onboarding_page.dart')
            .readAsStringSync();
    expect(
      onboarding,
      contains('crossAxisAlignment: CrossAxisAlignment.center'),
    );
  });

  test('no page uses the old 32px dividers or a 20px rail', () {
    for (final path in [
      'lib/src/features/onboarding/onboarding_page.dart',
      'lib/src/features/chat/appearance_settings_page.dart',
      'lib/src/features/chat/tts_settings_page.dart',
      'lib/src/features/chat/voice_settings_page.dart',
      'lib/src/features/chat/pair_picker_page.dart',
      'lib/src/features/chat/level_picker_page.dart',
      'lib/src/features/srs/deck_page.dart',
      'lib/src/features/srs/study_page.dart',
      'lib/src/features/srs/card_editor_page.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        isNot(contains('const Divider(height: 32)')),
        reason: '$path has a 32px divider',
      );
      expect(
        source,
        isNot(contains('EdgeInsets.fromLTRB(20,')),
        reason: '$path is off the 16px rail',
      );
    }
  });

  test('tight-width buttons are wrapped, including the download page', () {
    for (final path in [
      'lib/src/features/onboarding/onboarding_page.dart',
      'lib/src/features/chat/pair_picker_page.dart',
      'lib/src/features/srs/study_page.dart',
    ]) {
      expect(
        File(path).readAsStringSync(),
        contains('WideAction('),
        reason: path,
      );
    }
    final study = File('lib/src/features/srs/study_page.dart').readAsStringSync();
    // The rating row needs more than the generic 360 px cap: four labels sit
    // side by side, so it uses the card's 480 px bound instead.
    expect(study, contains('? Center('));
    expect(study, contains('BoxConstraints(maxWidth: 480)'));
    expect(study, isNot(contains('TextOverflow.ellipsis')));
  });
}
