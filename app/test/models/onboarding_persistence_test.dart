// Onboarding now chooses starting values for six settings. They must be
// written to the SAME config keys the settings UI uses, otherwise the app would
// show one choice on the welcome screen and another in settings after boot.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('onboarding writes all six choices to the shared config keys', () {
    final startup = File('lib/src/app_startup.dart').readAsStringSync();
    final onboarding =
        File('lib/src/features/onboarding/onboarding_page.dart')
            .readAsStringSync();

    for (final key in [
      "kConfigOnlineTranslations: picked.onlineTranslations",
      "kConfigWordLookupSource: wordLookupSourceFromConfig(",
      "'themeMode': picked.themeMode",
      "'themePreset': picked.themePreset",
      "kConfigPackId: picked.packId",
      "kConfigTargetLang: picked.targetLang",
      "kConfigNativeLang: picked.nativeLang",
      "'level': picked.level",
      "kConfigOnlineTts: picked.onlineTts",
      "kConfigOnlineTtsVoice: edgePersonaFromConfig(",
      "kConfigOnlineTtsSpeed: picked.onlineTtsSpeed",
      "'voiceId': picked.localVoiceId",
    ]) {
      expect(startup, contains(key), reason: '$key missing from _markOnboarded');
    }
    expect(startup, contains('OnboardingChoices? choices'));
    expect(startup, contains('choices: choices'));
    // The notifiers must be updated too: main.dart observes the theme before
    // ChatPage gets a chance to re-read config.json.
    expect(startup, contains('OnlineTranslationsController.enabled.value ='));
    expect(startup, contains('WordLookupSourceController.source.value ='));
    expect(startup, contains('AppThemeController.setFromConfig('));

    expect(onboarding, contains('class OnboardingChoices'));
    expect(onboarding, contains('stepTheme'));
    expect(onboarding, contains('stepPreferences'));
    expect(onboarding, contains('stepPair'));
    expect(onboarding, contains('stepVoice'));
    expect(onboarding, contains("'Your language pair'"));
    expect(onboarding, contains('How should it work?'));
    expect(onboarding, contains('Starting values only'));
    // Theme is its own first full page and applies live, not at the end.
    expect(onboarding, contains("'Choose a theme'"));
    expect(
      onboarding,
      contains('AppThemeController.preset.value = preset'),
    );
    expect(
      onboarding,
      contains('AppThemeController.themeMode.value ='),
    );
  });
}
