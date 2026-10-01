// The app says "dot" out loud.
//
// Reported: instead of ignoring punctuation, the TTS reads it, so a "." comes out
// as the word "dot". The text in the log is clean -- ordinary sentences with
// ordinary full stops -- so the question is whether the MODEL pronounces the
// characters. Measured, by synthesising the same sentence with and without its
// punctuation (tool/tts_punct_probe.dart): a spoken word costs real time, a pause
// costs almost none.
//
//   three full stops        +172ms   a pause, leave it alone
//   a trailing full stop      +0ms   ignored, fine
//   "Work is just... boring" +681ms  SPOKEN
//   "Я — водитель"           +338ms  SPOKEN
//   a lone "." on its own   1514ms   SPOKEN
//
// So sentence punctuation stays -- the pauses are what make speech sound like
// speech. What goes is what a person would never say out loud.
//
// This is checked as text, not as audio, because the audio behaviour is already
// measured above and would need a human ear to confirm. What these tests protect
// is the much more likely accident: stripping something that carries meaning, or
// a pause, or an entire language.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/for_speech.dart';

void main() {
  group('measured offenders', () {
    test('an ellipsis becomes a single stop', () {
      expect(forSpeech('Work is just... boring sometimes.'),
          'Work is just. boring sometimes.');
      expect(forSpeech('wait...'), 'wait.');
      expect(forSpeech('hmm…'), 'hmm.');
      expect(forSpeech('really?!'), 'really?!');
    });

    test('dashes go, because a voice has no dashes', () {
      expect(forSpeech('Я — водитель, ты — пассажир.'),
          'Я водитель, ты пассажир.');
      // A space, not nothing: "onetwo" would be read as a single word.
      expect(forSpeech('one–two'), 'one two');
    });

    test('quotes and decorations go', () {
      expect(forSpeech('сценку «такси». Давай.'), 'сценку такси. Давай.');
      expect(forSpeech('**bold** and _under_'), 'bold and under');
      expect(forSpeech('Wow! 🔥 That was wild.'), 'Wow! That was wild.');
    });
  });

  group('what must survive untouched', () {
    test('sentence punctuation, which is the pause', () {
      // Removing these would make a reply sound like one long run-on sentence.
      const text = 'Pushkina Street. Got it. Just relax! Really? Yes; fine.';
      expect(forSpeech(text), text);
    });

    test('Japanese, including its own sentence punctuation', () {
      // The ideographic full stop is a pause in Japanese, exactly like a Latin
      // one, and this app teaches Japanese. It becomes a full stop so the pause
      // is still there in a form the model treats as silence.
      expect(forSpeech('これはテストです。元気？'), 'これはテストです.元気?');
      expect(forSpeech('元気、元気。'), '元気,元気.');
    });

    test('Russian and Cyrillic', () {
      expect(forSpeech('Я водитель, ты пассажир.'), 'Я водитель, ты пассажир.');
      expect(forSpeech('Извини, я опоздала.'), 'Извини, я опоздала.');
    });

    test('digits, and the hyphen in a number range', () {
      expect(forSpeech('Price: 5-10 dollars; ok?'), 'Price: 5-10 dollars; ok?');
    });

    test('accents and other combining marks', () {
      expect(forSpeech('café mañana naïve'), 'café mañana naïve');
    });
  });

  group('shape', () {
    test('output is trimmed and never has doubled spaces', () {
      expect(forSpeech('  a   b  '), 'a b');
      expect(forSpeech('a — b'), 'a b');
    });

    test('an empty result stays empty rather than becoming punctuation', () {
      expect(forSpeech('...'), '');
      expect(forSpeech('. . .'), '');
      expect(forSpeech('«»'), '');
    });

    test('leaves nothing that could be read as a word', () {
      // The whole failure was a character becoming a word, so assert the output
      // contains no character outside the set a voice can pronounce.
      for (final input in [
        'a.b,c!d?e;f:g—h«i»j🔥k',
        '...',
        '"quoted" (aside) [note]',
      ]) {
        final out = forSpeech(input);
        expect(RegExp(r'[^\p{L}\p{N}\p{M} ,.!?;:\-]', unicode: true)
                .hasMatch(out),
            isFalse,
            reason: 'unpronounceable character survived: "$out" from "$input"');
      }
    });
  });
}
