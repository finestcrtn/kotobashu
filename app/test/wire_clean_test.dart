import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/text/wire_clean.dart';

void main() {
  group('cleanSpeechText', () {
    test('strips exact wire markers, keeps content', () {
      expect(
        cleanSpeechText('<speech>今日は良い天気です。</speech>'),
        '今日は良い天気です。',
      );
      expect(
        cleanSpeechText('a<speech>b</speech>c<json>d</json>e'),
        'abcde',
      );
      expect(cleanSpeechText('no markers here'), 'no markers here');
    });

    test('strips tolerant/attribute/whitespace tag variants', () {
      expect(cleanSpeechText('<speech >今日は。</speech>'), '今日は。');
      expect(cleanSpeechText('<Speech>くつろぎます</Speech>'), 'くつろぎます');
      expect(
        cleanSpeechText('<speech>\nはい、そうです。</speech>'),
        'はい、そうです。',
      );
      expect(cleanSpeechText('x</Speech >y'), 'xy');
    });

    test('strips partial tags split across stream chunks', () {
      // `</spe` + `ech>` concatenate into the full close tag mid-stream — the
      // combined form must never survive.
      expect(cleanSpeechText('終わりです。</speech>と思った'), '終わりです。と思った');
      expect(cleanSpeechText('こんにちは。<speech>'), 'こんにちは。');
      // Whatever junk shape slips through, no angle brackets may remain.
      for (final s in ['a<spe b>c', 'x<spe', 'ech>y']) {
        final out = cleanSpeechText(s);
        expect(out.contains('<'), isFalse, reason: '«$s» → «$out»');
        expect(out.contains('>'), isFalse, reason: '«$s» → «$out»');
      }
    });

    test('never leaves angle brackets in TTS-bound text', () {
      for (final s in [
        '<speech>おはよう</speech> <speech>',
        '<json>{"x":1}</json>after',
        'そうですね。>おやすみ',
      ]) {
        final out = cleanSpeechText(s);
        expect(out.contains('<'), isFalse, reason: '«$s» → «$out»');
        expect(out.contains('>'), isFalse, reason: '«$s» → «$out»');
      }
    });

    test('collapses whitespace and trims', () {
      expect(cleanSpeechText('  はい。   そうです。  '), 'はい。 そうです。');
    });
  });
}