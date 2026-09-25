import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';

void main() {
  group('Speech extraction - malformed tags', () {
    test('Model wrote </json> instead of </speech> - no JSON leak', () {
      final raw = '<speech>ありがとう！すぐジュース持ってくるよ。少々お待ちください。</json>'
          '<json>{"has_correction": false, "suggested_replies": ["わかりました", "ありがとう"]}</json>';
      final r = parseStructuredReply(raw);
      expect(r.speechText, contains('ありがとう'));
      expect(r.speechText, isNot(contains('{')));
      expect(r.speechText, isNot(contains('</json>')));
      expect(r.suggestedReplies, hasLength(2));
    });

    test('Normal correct tags work', () {
      final raw = '<speech>いらっしゃいませ！今日は何をお探しですか？</speech>'
          '<json>{"has_correction": false, "suggested_replies": ["コーヒーをください", "お水をください"]}</json>';
      final r = parseStructuredReply(raw);
      expect(r.speechText, 'いらっしゃいませ！今日は何をお探しですか？');
      expect(r.suggestedReplies, hasLength(2));
    });

    test('No tags at all - plain text fallback', () {
      final raw = 'こんにちは！カフェのシナリオはどう？';
      final r = parseStructuredReply(raw);
      expect(r.speechText, contains('こんにちは'));
    });

    test('</json> close tag instead of </speech> with café content', () {
      final raw = '<speech>いらっしゃいませ！お席へどうぞ。</json>'
          '<json>{"has_correction":false,"suggested_replies":["ありがとう","すみません"]}</json>';
      final r = parseStructuredReply(raw);
      expect(r.speechText, contains('いらっしゃいませ'));
      expect(r.speechText, isNot(contains('{')));
      expect(r.suggestedReplies, hasLength(2));
    });

    test('Speech before <json> without any close tag', () {
      final raw = '<speech>お待たせしました。コーヒーでございます。<json>{"has_correction":false,"suggested_replies":["ありがとう"]}</json>';
      final r = parseStructuredReply(raw);
      expect(r.speechText, contains('お待たせしました'));
      expect(r.speechText, isNot(contains('{')));
    });
  });
}
