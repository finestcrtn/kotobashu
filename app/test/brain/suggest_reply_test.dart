import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/suggest_reply.dart';

void main() {
  group('buildFlippedMessages', () {
    test('swaps every user<->assistant role, preserves order + content', () {
      final history = [
        {'role': 'user', 'content': 'How are you?'},
        {'role': 'assistant', 'content': 'good, what about you?'},
        {'role': 'user', 'content': 'pretty good'},
      ];
      final flipped = buildFlippedMessages(history);
      expect(flipped, [
        {'role': 'assistant', 'content': 'How are you?'},
        {'role': 'user', 'content': 'good, what about you?'},
        {'role': 'assistant', 'content': 'pretty good'},
      ]);
      // Input untouched.
      expect(history[0]['role'], 'user');
    });

    test('empty history flips to empty', () {
      expect(buildFlippedMessages([]), isEmpty);
    });

    test('last LLM-A reply reads as a user message in the flipped frame', () {
      final history = [
        {'role': 'user', 'content': 'こんにちは'},
        {'role': 'assistant', 'content': 'こんにちは！元気？'},
      ];
      final flipped = buildFlippedMessages(history);
      expect(flipped.last, {'role': 'user', 'content': 'こんにちは！元気？'});
    });
  });

  group('cleanSuggestion', () {
    test('strips quotes/markup and trims', () {
      expect(cleanSuggestion('"I am good too"'), 'I am good too');
      expect(cleanSuggestion('  うん、行こう！  '), 'うん、行こう！');
    });

    test('rejects empty and too-short lines', () {
      expect(cleanSuggestion(''), isNull);
      expect(cleanSuggestion('  '), isNull);
      expect(cleanSuggestion('a'), isNull);
    });

    test('rejects a line mirroring the last assistant reply', () {
      expect(
        cleanSuggestion('good, what about you?',
            lastAssistantLine: 'good, what about you?'),
        isNull,
      );
      expect(
        cleanSuggestion('I am good too',
            lastAssistantLine: 'good, what about you?'),
        'I am good too',
      );
    });
  });
}
