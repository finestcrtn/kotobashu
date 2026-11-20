// Per-chunk TTS speed: Japanese and Korean are read too fast at the global
// speed setting, so those chunks alone get a tunable slowdown. The setting and
// the config keep the user's own value; only the synthesis call is adjusted.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';

void main() {
  test('the slowdown factor is an easily tunable constant', () {
    expect(kCjkTtsSpeedFactor, 0.8);
    expect(kCjkTtsSpeedFactor, lessThan(1.0));
    expect(kCjkTtsSpeedFactor, greaterThan(0.5));
  });

  test('Latin and Cyrillic chunks keep the exact user speed', () {
    for (final text in [
      'Hello, how are you?',
      'Très bien, merci.',
      'C est intéressant.',
      'Это интересно.',
    ]) {
      expect(ttsSpeedForChunk(0.9, text), 0.9, reason: text);
    }
  });

  test('Japanese kana and kanji chunks are slowed by the factor', () {
    for (final text in [
      'こんにちは。',
      '今日はいい天気ですね。',
      'Mixed: 銀行に行った。',
    ]) {
      expect(
        ttsSpeedForChunk(0.9, text),
        closeTo(0.9 * kCjkTtsSpeedFactor, 1e-9),
        reason: text,
      );
    }
  });

  test('Korean Hangul chunks are slowed by the factor', () {
    for (final text in ['안녕하세요.', '오늘 날씨가 좋아요.', 'Yes, 좋아요.']) {
      expect(
        ttsSpeedForChunk(0.9, text),
        closeTo(0.9 * kCjkTtsSpeedFactor, 1e-9),
        reason: text,
      );
    }
  });

  test('the adjusted speed is clamped to the model range', () {
    // 0.5 * 0.8 = 0.4, below the slider floor. The worker must never receive
    // an out-of-range speed, even at the slowest user setting.
    expect(ttsSpeedForChunk(kMinSpeechSpeed, 'こんにちは'), kMinSpeechSpeed);
    expect(ttsSpeedForChunk(kMinSpeechSpeed, '안녕하세요'), kMinSpeechSpeed);
    expect(ttsSpeedForChunk(kMaxSpeechSpeed, 'こんにちは'),
      closeTo(kMaxSpeechSpeed * kCjkTtsSpeedFactor, 1e-9));
  });

  test('the worker call uses the per-chunk speed, not the stored setting', () {
    final src = File('lib/src/core/speech/speech_service.dart')
        .readAsStringSync();
    expect(src, contains('ttsSpeedForChunk(_activeSpeed, seg)'));
    expect(src, contains('speed: chunkSpeed'));
    // The stored setting must not be mutated by the adjustment.
    expect(src, isNot(contains('_activeSpeed *= kCjkTtsSpeedFactor')));
  });
}
