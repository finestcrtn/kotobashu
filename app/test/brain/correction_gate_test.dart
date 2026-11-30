// The proofreader must never see a hidden roleplay initiator, and a learner's
// native-language sentence is not a target-language mistake.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correction_gate.dart';
import '../support/language_model.dart';

void main() {
  ensureLanguageModelLoaded();
  group('hidden turns are never corrected', () {
    test('a normal user turn is eligible', () {
      expect(
        shouldCorrectUserTurn(hidden: false, sent: 'Hallo', shown: 'Hallo'),
        isTrue,
      );
    });

    test('the roleplay initiator (sent != shown) is skipped', () {
      expect(
        shouldCorrectUserTurn(
          hidden: false,
          sent: "let's roleplay in german. scene: pharmacy. you are ...",
          shown: 'Ja, los geht\'s',
        ),
        isFalse,
      );
    });

    test('an explicitly hidden turn is skipped', () {
      expect(
        shouldCorrectUserTurn(hidden: true, sent: 'Hallo', shown: 'Hallo'),
        isFalse,
      );
    });
  });

  group('native-only text is not target-language text', () {
    bool de(String text) =>
        hasTargetLanguageText(text: text, target: 'de', native: 'en');

    test('German sentences pass', () {
      expect(de('Ich gehe heute ins Kino.'), isTrue);
      expect(de('Das Wetter ist schön.'), isTrue);
      expect(de('müde'), isTrue, reason: 'umlaut is a strong German signal');
    });

    test('common German replies pass the same-script gate', () {
      expect(
        de('Du bist echt so chill. So entspannt. Was machst du jetzt '
            'eigentlich?'),
        isTrue,
      );
      expect(
        de('Cool. Wo willst du essen gehen? Where do you want to go eat?'),
        isTrue,
      );
    });

    test('English-only sentences are skipped for a German target', () {
      expect(de('What did you do yesterday?'), isFalse);
      expect(de('I think the weather is nice today.'), isFalse);
      expect(de('breaking bad'), isFalse);
    });

    test('mixed sentences pass so the German part can be checked', () {
      expect(de('Ich bin müde but I had a great day'), isTrue);
    });

    test('different-script pairs still use the script check', () {
      expect(
        hasTargetLanguageText(text: 'こんにちは', target: 'ja', native: 'en'),
        isTrue,
      );
      expect(
        hasTargetLanguageText(text: 'Привет', target: 'ru', native: 'en'),
        isTrue,
      );
      expect(
        hasTargetLanguageText(text: 'hello', target: 'ja', native: 'en'),
        isFalse,
      );
    });

    test('empty text never passes', () {
      expect(de('   '), isFalse);
    });
  });
}
