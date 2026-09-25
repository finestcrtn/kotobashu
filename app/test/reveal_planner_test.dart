import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/reveal_planner.dart';

bool hasNoLoneSurrogates(String s) {
  for (var i = 0; i < s.length; i++) {
    final u = s.codeUnitAt(i);
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 >= s.length) return false;
      final next = s.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return false;
      i++;
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

void main() {
  group('TextRevealPlanner - Japanese (no spaces)', () {
    late TextRevealPlanner planner;
    setUpAll(() {
      planner = TextRevealPlanner('これはテストです。');
    });

    test('each Japanese character is its own token', () {
      // こ れ は テ ス ト で す 。  -> 9 characters
      expect(planner.tokens.length, 9);
    });

    test('every CJK token has weight 1', () {
      for (final t in planner.tokens) {
        expect(t.weight, 1);
      }
    });

    test('total weight equals character count', () {
      expect(planner.totalWeight, 9);
    });

    test('progress 1 shows the entire original text', () {
      expect(planner.tokenCountForProgress(1.0), 9);
      expect(planner.revealText(9), 'これはテストです。');
    });

    test('reveal preserves exact original characters (prefix)', () {
      final count = planner.tokenCountForProgress(0.5); // halfway
      final shown = planner.revealText(count);
      expect('これはテストです。'.startsWith(shown), isTrue);
      expect(shown.length, count);
    });

    test('early progress shows only the first characters', () {
      expect(planner.tokenCountForProgress(0.0), 1);
    });
  });

  group('TextRevealPlanner - English (spaces)', () {
    late TextRevealPlanner planner;
    setUpAll(() {
      planner = TextRevealPlanner('Hello world!');
    });

    test('splits latin text into whole words with punctuation', () {
      expect(planner.tokens.length, 2);
      expect(planner.tokens[0].weight, 5); // "Hello"
      expect(planner.tokens[1].weight, 6); // "world!"
    });

    test('weights are proportional to word length', () {
      // "Hello" (5) + "world!" (6) => total 11
      expect(planner.totalWeight, 11);
      // Slightly past 5/11 of the clip should still be showing the first word.
      expect(planner.tokenCountForProgress(0.1), 1);
      // Past 5/11 reveals the whole sentence.
      expect(planner.tokenCountForProgress(0.6), 2);
    });

    test('revealed words are never cut mid-word', () {
      final shown = planner.revealText(planner.tokenCountForProgress(0.1));
      expect(shown, 'Hello');
    });
  });

  group('TextRevealPlanner - formatting preservation', () {
    test('double spaces and newlines are preserved exactly', () {
      final planner = TextRevealPlanner('A  B\nC');
      expect(planner.revealText(planner.tokens.length), 'A  B\nC');
    });

    test('mixed Japanese and English text', () {
      final planner = TextRevealPlanner('こんにちは world');
      expect(planner.tokens.length, 6); // 5 kana + 1 word
      expect(planner.revealText(planner.tokens.length), 'こんにちは world');
    });

    test('single word with punctuation stays one token', () {
      final planner = TextRevealPlanner('hello,');
      expect(planner.tokens.length, 1);
      expect(planner.totalWeight, 6);
    });
  });

  group('TextRevealPlanner - monotonic reveal', () {
    test('tokenCountForProgress never decreases with progress', () {
      final planner = TextRevealPlanner(
        'This is a longer English sentence for testing reveal monotonicity.',
      );
      var prev = -1;
      for (var p = 0.0; p <= 1.001; p += 0.05) {
        final n = planner.tokenCountForProgress(p);
        expect(n, greaterThanOrEqualTo(prev));
        prev = n;
      }
      expect(prev, planner.tokens.length);
    });
  });

  group('TextRevealPlanner - supplementary characters (emojis)', () {
    test('full reveal keeps a trailing emoji intact (no lone surrogate)', () {
      final planner = TextRevealPlanner('こんにちは😊');
      final shown = planner.revealText(planner.tokens.length);
      expect(shown, 'こんにちは😊');
      expect(hasNoLoneSurrogates(shown), isTrue);
    });

    test('prefix reveal up to and including the emoji keeps it whole', () {
      final planner = TextRevealPlanner('こんにちは😊世界');
      expect(planner.revealText(6), 'こんにちは😊');
      expect(planner.revealText(planner.tokens.length), 'こんにちは😊世界');
    });

    test('emoji is part of a whole-token (never cut mid-emoji)', () {
      final planner = TextRevealPlanner('hello😊world');
      expect(planner.tokens.length, 1);
      expect(planner.revealText(1), 'hello😊world');
    });

    test('reveal never splits a proper surrogate pair', () {
      final planner = TextRevealPlanner('abc😀def');
      for (var p = 0.0; p <= 1.0001; p += 0.1) {
        final n = planner.tokenCountForProgress(p);
        final shown = planner.revealText(n);
        expect(shown.isEmpty || shown == 'abc😀def', isTrue,
            reason: 'whole word token never cuts mid-emoji');
        expect(hasNoLoneSurrogates(shown), isTrue);
      }
    });
  });
}