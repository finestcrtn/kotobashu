// The labeler must compare ONLY the two languages of the active pair. The
// whole point of restricting fastText is that a third language scoring higher
// across all 176 labels cannot steal a short segment.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/tts_language_labeler.dart';
import 'package:kotoba/src/core/speech/speech_worker.dart';

class _FakeScorer implements LanguageScorer {
  _FakeScorer(this.scores);
  final List<({String label, double probability})> scores;

  @override
  List<({String label, double probability})> scoreAll(String text) => scores;
}

void main() {
  group('pair-restricted language detection', () {
    test('a higher-scoring third language cannot win', () {
      final labeler = TtsLanguageLabeler(
        scorer: _FakeScorer([
          (label: 'es', probability: 0.95),
          (label: 'en', probability: 0.40),
          (label: 'de', probability: 0.30),
        ]),
      );
      final r = labeler.labelDetailed(
        'I think so too.',
        target: 'de',
        native: 'en',
      );
      expect(r.lang, 'en');
      expect(r.source, 'detector');
      expect(r.targetScore, 0.30);
      expect(r.nativeScore, 0.40);
    });

    test('the top pair language wins even when it is not the target', () {
      final italian = TtsLanguageLabeler(
        scorer: _FakeScorer([
          (label: 'it', probability: 0.61),
          (label: 'en', probability: 0.09),
        ]),
      );
      final english = TtsLanguageLabeler(
        scorer: _FakeScorer([
          (label: 'en', probability: 0.61),
          (label: 'it', probability: 0.09),
        ]),
      );
      expect(
        italian.label('Ah, capisco.', target: 'it', native: 'en'),
        'it',
      );
      expect(
        english.label('You understand', target: 'it', native: 'en'),
        'en',
      );
    });

    test('neither pair language scored falls back to script', () {
      final labeler = TtsLanguageLabeler(
        scorer: _FakeScorer([(label: 'en', probability: 0.55)]),
      );
      expect(labeler.isReady, isTrue);
      // 'Привет' is Cyrillic; the pair's Cyrillic code must win, not the
      // unrelated language fastText happened to return.
      final r = labeler.labelDetailed(
        'Привет',
        target: 'de',
        native: 'ru',
      );
      expect(r.source, 'script');
      expect(r.lang, 'ru');
    });

    test('with no scorer the script fallback still labels correctly', () {
      final labeler = TtsLanguageLabeler();
      expect(labeler.isReady, isFalse);
      expect(labeler.label('Привет как дела', target: 'de', native: 'ru'),
          'ru');
      expect(labeler.label('Guten Tag', target: 'de', native: 'ru'), 'de');
      expect(labeler.label('こんにちは', target: 'ja', native: 'en'), 'ja');
      expect(labeler.label('안녕하세요', target: 'ko', native: 'en'), 'ko');
    });

    test('empty text is labelled with the target', () {
      final labeler = TtsLanguageLabeler();
      expect(labeler.label('   ', target: 'de', native: 'ru'), 'de');
    });
  });

  group('the language reaches Supertonic generation', () {
    test('extra carries lang alongside the reliability knobs', () {
      final extra = generationExtra('de');
      expect(extra['lang'], 'de');
      expect(extra['seed'], 20260828);
      expect(extra['temperature'], 0.7);
      expect(extra['top_k'], 50);
      expect(extra['top_p'], 0.9);
    });

    test('a null label leaves the model language-agnostic', () {
      expect(generationExtra(null).containsKey('lang'), isFalse);
      expect(generationExtra('').containsKey('lang'), isFalse);
    });
  });
}
