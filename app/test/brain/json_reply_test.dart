// parseStructuredReply is still used for the model's JSON wire format and for
// legacy/hand-edited replies. Its rich metadata contract (mistake, better
// phrase, progress topic, scene negotiation) was removed; only the speech, the
// correction flag and the follow-up suggestion are live. This file pins those.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';

void main() {
  group('parseStructuredReply', () {
    test('a JSON object yields speech, correction flag and one suggestion', () {
      final r = parseStructuredReply(
        '{"reply":"Das Wetter ist schön.","has_correction":true,'
        '"suggested_reply":"Und morgen?"}',
      );
      expect(r.speechText, 'Das Wetter ist schön.');
      expect(r.hasCorrection, isTrue);
      expect(r.suggestedReplies, ['Und morgen?']);
      expect(r.isValid, isTrue);
    });

    test('a missing suggestion is generated, never an empty chip list', () {
      final r = parseStructuredReply(
        '{"reply":"Hallo.","has_correction":false}',
      );
      expect(r.speechText, 'Hallo.');
      expect(r.hasCorrection, isFalse);
      expect(r.suggestedReplies, isNotEmpty);
    });

    test('legacy plural suggestion keys are still accepted', () {
      final r = parseStructuredReply(
        '{"reply":"Hallo.","suggested_replies":["Wie geht es dir?","Und du?"]}',
      );
      expect(r.suggestedReplies, ['Wie geht es dir?', 'Und du?']);
    });

    test('plain text degrades to speech with a generated suggestion', () {
      final r = parseStructuredReply('Just a plain spoken line.');
      expect(r.speechText, 'Just a plain spoken line.');
      expect(r.hasCorrection, isFalse);
      expect(r.suggestedReplies, isNotEmpty);
      expect(r.isValid, isTrue);
    });

    test(
      'a mangled object still yields its speech via the tolerant fallback',
      () {
        final r = parseStructuredReply(
          '{"reply": "Sorry, I meant yesterday." "has_correction": true,}',
        );
        expect(r.speechText, contains('Sorry, I meant yesterday.'));
        expect(r.isValid, isTrue);
      },
    );

    test('empty speech is invalid', () {
      final r = parseStructuredReply('{"reply":"   "}');
      expect(r.isValid, isFalse);
    });
  });
}
