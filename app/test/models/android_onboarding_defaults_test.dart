import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/features/onboarding/onboarding_page.dart';

void main() {
  group('onboarding starting choices', () {
    test('desktop keeps local translations, local lookup and local voice', () {
      final d = onboardingDefaultsFor(android: false);
      expect(d.onlineTranslations, isFalse);
      expect(d.wordLookupSource, kWordLookupSourceGoogle);
      expect(d.onlineTts, isFalse);
    });

    test('Android only differs by leaving translations online', () {
      final d = onboardingDefaultsFor(android: true);
      expect(d.onlineTranslations, isTrue);
      expect(d.wordLookupSource, kWordLookupSourceGoogle);
      // Local voice on => the download step includes the TTS model. Choosing
      // "Online speech" in the UI is how the user declines that download.
      expect(d.onlineTts, isFalse);
    });
  });
}
