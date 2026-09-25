import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';

void main() {
  group('parseStructuredReply', () {
    test('pure JSON: reply is the spoken text, rest is metadata', () {
      final r = parseStructuredReply(
        '{"reply":"いいね！外で食べたいね。カフェ行く？",'
        '"has_correction":true,"user_mistake":"そとでたべたい",'
        '"better_phrase":"外で食べたい！","explanation":"Use 外.",'
        '"suggested_replies":["うん、行こう！","紅茶がいいな"],'
        '"progress_topic":"eating_out"}',
      );

      expect(r.speechText, 'いいね！外で食べたいね。カフェ行く？');
      expect(r.hasCorrection, isTrue);
      expect(r.userMistake, 'そとでたべたい');
      expect(r.betterPhrase, '外で食べたい！');
      expect(r.explanation, 'Use 外.');
      expect(r.suggestedReplies, ['うん、行こう！', '紅茶がいいな']);
      expect(r.progressTopic, 'eating_out');
      expect(r.isValid, isTrue);
    });

    test('minimal JSON: only reply and has_correction', () {
      final r = parseStructuredReply(
        '{"reply":"コーヒーがほしい、と言うよ！","has_correction":false,'
        '"suggested_replies":["うん","いいね"]}',
      );
      expect(r.speechText, 'コーヒーがほしい、と言うよ！');
      expect(r.hasCorrection, isFalse);
    });

    test('plain-text reply without JSON degrades to the whole text', () {
      final r = parseStructuredReply('おはようございます。');
      expect(r.speechText, 'おはようございます。');
      expect(r.isValid, isTrue);
    });

    test('JSON wrapped in fences / trailing commas tolerated', () {
      final r = parseStructuredReply(
        '```json\n{"reply":"こんにちは","has_correction":true,'
        '"suggested_replies":["A"]}\n```',
      );
      expect(r.speechText, 'こんにちは');
      expect(r.hasCorrection, isTrue);
    });

    test('missing/invalid json leaves metadata empty but reply intact', () {
      final r = parseStructuredReply('こんにちは');
      expect(r.speechText, 'こんにちは');
      expect(r.isValid, isTrue);
      expect(r.hasCorrection, isFalse);
      expect(r.suggestedReplies, isEmpty);
    });

    test('end_of_scene and turn_type are parsed', () {
      final scene = parseStructuredReply(
        '{"reply":"今日はここまでにしよう。","has_correction":false,'
        '"end_of_scene":true,"turn_type":"conversation"}',
      );
      expect(scene.endOfScene, isTrue);
      expect(scene.turnType, 'conversation');

      final info = parseStructuredReply(
        '{"reply":"「そと」means outside.","has_correction":false,'
        '"turn_type":"info","suggested_replies":[],"progress_topic":null}',
      );
      expect(info.turnType, 'info');
      expect(info.endOfScene, isFalse);
      expect(info.suggestedReplies, isEmpty);

      // Absent fields default safely.
      final plain = parseStructuredReply('{"reply":"はい"}');
      expect(plain.endOfScene, isFalse);
      expect(plain.turnType, isNull);

      // Info turns never carry chips, even if the model emits them.
      final infoWithChips = parseStructuredReply(
        '{"reply":"意味は退屈だよ。","turn_type":"info",'
        '"suggested_replies":["A","B"]}',
      );
      expect(infoWithChips.turnType, 'info');
      expect(infoWithChips.suggestedReplies, isEmpty);
    });

    test('empty reply is invalid', () {
      expect(parseStructuredReply('{"reply":"","has_correction":false}').isValid,
          isFalse);
    });

    test('sparse JSON: omitted keys default; only present fields are read',
        () {
      final sparse = parseStructuredReply(
        '{"reply":"はい","has_correction":false,'
        '"suggested_replies":["散歩に行こう。"]}',
      );
      expect(sparse.hasCorrection, isFalse);
      expect(sparse.suggestedReplies, ['散歩に行こう。']);
      expect(sparse.userMistake, isNull);
      expect(sparse.betterPhrase, isNull);
      expect(sparse.explanation, isNull);
      expect(sparse.progressTopic, isNull);
      expect(sparse.endOfScene, isFalse);
      expect(sparse.turnType, isNull);

      // A correction adds only the mistake fields.
      final corrected = parseStructuredReply(
        '{"reply":"なおした。","has_correction":true,'
        '"user_mistake":"パンの食べます","better_phrase":"パンを食べます"}',
      );
      expect(corrected.hasCorrection, isTrue);
      expect(corrected.userMistake, 'パンの食べます');
      expect(corrected.betterPhrase, 'パンを食べます');
      expect(corrected.explanation, isNull);
      expect(corrected.endOfScene, isFalse);

      // An info turn sets turn_type; a scene end sets end_of_scene.
      final info = parseStructuredReply(
        '{"reply":"「そと」は外です。","has_correction":false,"turn_type":"info"}',
      );
      expect(info.turnType, 'info');
      final ended = parseStructuredReply(
        '{"reply":"今日はここまで。","has_correction":false,"end_of_scene":true}',
      );
      expect(ended.endOfScene, isTrue);
    });

    test('mode field is parsed; unknown values are ignored', () {
      final learn = parseStructuredReply(
        '{"reply":"じゃあ勉強しよう。","has_correction":false,"mode":"learn"}',
      );
      expect(learn.mode, 'learn');

      final rp = parseStructuredReply(
        '{"reply":"はい。","has_correction":false,"mode":"roleplay"}',
      );
      expect(rp.mode, 'roleplay');

      // Absent -> keep current; garbage -> ignored.
      expect(parseStructuredReply('{"reply":"はい"}').mode, isNull);
      expect(
          parseStructuredReply('{"reply":"はい","mode":"wat"}').mode, isNull);
    });

    test('proposed_scene is parsed for roleplay proposals', () {
      final proposed = parseStructuredReply(
        '{"reply":"カフェで店員ごっこをしよう。どう？",'
        '"has_correction":false,"proposed_scene":"cafe_barista"}',
      );
      expect(proposed.proposedScene, 'cafe_barista');
      expect(parseStructuredReply('{"reply":"はい"}').proposedScene, isNull);
    });

    test('type coercion: non-string fields become null/defaults', () {
      final r = parseStructuredReply(
        '{"reply":"はい","has_correction":"yes",'
        '"user_mistake":123,"suggested_replies":[5, null, "okà"]}',
      );
      expect(r.hasCorrection, isFalse);
      expect(r.userMistake, isNull);
      expect(r.suggestedReplies, ['okà']);
    });

    test('mistake fields are dropped unless has_correction is true', () {
      // Model emitted fields but the flag is false — fields must be ignored.
      final no = parseStructuredReply(
        '{"reply":"はい","has_correction":false,'
        '"user_mistake":"x","better_phrase":"y","explanation":"z"}',
      );
      expect(no.hasCorrection, isFalse);
      expect(no.userMistake, isNull);
      expect(no.betterPhrase, isNull);
      expect(no.explanation, isNull);

      // With the flag on, fields pass through.
      final yes = parseStructuredReply(
        '{"reply":"はい","has_correction":true,'
        '"user_mistake":"x","better_phrase":"y","explanation":"z"}',
      );
      expect(yes.hasCorrection, isTrue);
      expect(yes.userMistake, 'x');
      expect(yes.betterPhrase, 'y');
      expect(yes.explanation, 'z');
    });
  });

  group('wire-marker leak guards', () {
    test('stripWireMarkers removes every stray wire tag', () {
      expect(
        stripWireMarkers('今日は良い天気です。'),
        '今日は良い天気です。',
      );
      expect(
        stripWireMarkers('a<speech>b</speech>c<json>d</json>e'),
        'abcde',
      );
      expect(stripWireMarkers('no markers here'), 'no markers here');
    });

    test('stray wire markers in reply field are cleaned', () {
      final r = parseStructuredReply(
        '{"reply":"こんにちは。<speech>","has_correction":false}',
      );
      expect(r.speechText.contains('<'), isFalse);
    });

    test('legacy speech_text fallback is also marker-cleaned', () {
      final r = parseStructuredReply(
        '{"speech_text":"こんにちは。</speech>","has_correction":false}',
      );
      expect(r.speechText, 'こんにちは。');
    });

    test('plain text with stray markers is cleaned', () {
      final r = parseStructuredReply(
        'おはよう。今日は。<json>{"has_correction":false}</json>',
      );
      expect(r.speechText.contains('<'), isFalse);
      expect(r.speechText.contains('今日は。'), isTrue);
    });
  });
}
