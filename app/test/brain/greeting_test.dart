import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/greeting.dart';

void main() {
  group('looksLikeGreeting', () {
    test('greetings and no-topic openers are detected', () {
      expect(looksLikeGreeting('こんにちは'), isTrue);
      expect(looksLikeGreeting('おはよう'), isTrue);
      expect(looksLikeGreeting('hello'), isTrue);
      expect(looksLikeGreeting('hi'), isTrue);
      expect(looksLikeGreeting('やあ'), isTrue);
      expect(looksLikeGreeting('勉強したい'), isTrue);
      expect(looksLikeGreeting('start'), isTrue);
    });

    test('real sentences / topics are not treated as greetings', () {
      expect(looksLikeGreeting('今日は何をするの？'), isFalse);
      expect(looksLikeGreeting('パンを食べます'), isFalse);
      expect(looksLikeGreeting('how to order food?'), isFalse);
      expect(looksLikeGreeting(''), isFalse);
    });
  });

  group('acceptance / rejection', () {
    test('yes-like short replies are acceptance', () {
      expect(looksLikeAcceptance('うん、やろう'), isTrue);
      expect(looksLikeAcceptance('いいね'), isTrue);
      expect(looksLikeAcceptance('ok'), isTrue);
      expect(looksLikeAcceptance('yes let\'s'), isTrue);
    });

    test('clear nos are rejection, long messages are neither', () {
      expect(looksLikeRejection('いや、違う'), isTrue);
      expect(looksLikeRejection('no thanks'), isTrue);
      expect(looksLikeAcceptance('今日は何をするの？'), isFalse);
      expect(looksLikeRejection('今日は何をするの？'), isFalse);
      expect(looksLikeAcceptance('もっと詳しく教えてくださいお願いします'), isFalse);
    });
  });
}