import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';

void main() {
  test('debug: exact failing raw from the 22:19:25 log', () {
    const raw =
        '{"reply": "I\'m doing well, thanks for asking!", "hascorrection": false, '
        '"suggestedreplies": ["Tell me about your day!", "Can you share a fun story?"], '
        '"explanation": "User didn\'t mention any errors; here\'s a friendly response.", '
        '"usermistake": "", "betterphrase": "Could you clarify that?", '
        '"explanation": "The user asked a simple question without needing correction."}';
    final r = parseStructuredReply(raw);
    // ignore: avoid_print
    print('SPEECH=[${r.speechText}]');
    // ignore: avoid_print
    print('RAW-PASSED=${r.speechText == raw}');
    expect(r.speechText, isNot(contains('{')));
    expect(r.speechText, isNot(contains('"')));
  });
}