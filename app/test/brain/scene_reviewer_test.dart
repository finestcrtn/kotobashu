import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/compaction/scene_reviewer.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';

class FakeClient extends LlmClient {
  FakeClient() : super(baseUrl: 'http://fake');
  String reply = '';
  List<String> prompts = [];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    prompts.add(messages.map((m) => m['content']).join('\n'));
    return reply;
  }
}

StoredTurn u(String t) => StoredTurn(role: 'user', text: t);
StoredTurn a(String t) => StoredTurn(role: 'assistant', text: t);

void main() {
  group('SceneReviewer.review', () {
    test('parses a report JSON and returns a SceneReport', () async {
      final client = FakeClient()
        ..reply = '```json\n'
            '{"spoken_wrap":"ここがちょっと苦手みたいだね。",'
            '"errors":[{"said":"パンの食べます","should_say":"パンを食べます",'
            '"why":"particle mistake","topic":"particles"},'
            '{"said":"行くます","should_say":"行きます","why":"verb form",'
            '"topic":"verbs"}],'
            '"strengths":["語彙が増えてるね"],'
            '"next_proposal":"次はレストランの注文を練習しようか？",'
            '"next_scene":"cafe_barista"}\n```';
      final reviewer = SceneReviewer(client: client);

      final report = await reviewer.review(
        sceneName: 'cafe_barista',
        turns: [u('こんにちは'), a('いらっしゃいませ。'), u('パンの食べます')],
        availableScenes: ['cafe_barista', 'shopping_clothes'],
      );

      expect(report, isNotNull);
      expect(report!.spokenWrap, contains('苦手'));
      expect(report.errors, hasLength(2));
      expect(report.errors.first.said, 'パンの食べます');
      expect(report.errors.first.shouldSay, 'パンを食べます');
      expect(report.errors.first.why, 'particle mistake');
      expect(report.errors.first.topic, 'particles');
      expect(report.strengths, ['語彙が増えてるね']);
      expect(report.nextProposal, contains('レストラン'));
      expect(report.nextScene, 'cafe_barista');
      // The prompt listed the available scenes.
      expect(client.prompts.single, contains('cafe_barista, shopping_clothes'));
    });

    test('returns null on empty/garbage replies and empty turns', () async {
      final client = FakeClient()..reply = 'Sorry, nothing to review.';
      final reviewer = SceneReviewer(client: client);

      expect(
        await reviewer.review(sceneName: 'x', turns: [u('hi')]),
        isNull,
      );
      expect(
        await reviewer.review(sceneName: 'x', turns: []),
        isNull,
      );
    });

    test('caps errors at maxErrors and strengths at 2', () async {
      final many = List.generate(
        8,
        (i) => '{"said":"e$i","should_say":"f$i","why":"w"}',
      ).join(',');
      final client = FakeClient()
        ..reply = '{"spoken_wrap":"ok",'
            '"errors":[$many],'
            '"strengths":["a","b","c"]}';
      final report = await SceneReviewer(client: client)
          .review(sceneName: 's', turns: [u('hi'), a('こんにちは')]);

      expect(report!.errors, hasLength(SceneReviewer.maxErrors));
      expect(report.strengths, hasLength(2));
    });

    test('drops non-errors where said == should_say', () async {
      final client = FakeClient()
        ..reply = '{"spoken_wrap":"ok",'
            '"errors":'
            '[{"said":"アイスでお願いします","should_say":"アイスでお願いします","why":"x"},'
            '{"said":"いきますます","should_say":"いきます","why":"verb form"}]}';
      final report = await SceneReviewer(client: client)
          .review(sceneName: 's', turns: [u('hi'), a('こんにちは')]);

      expect(report!.errors, hasLength(1));
      expect(report.errors.single.said, 'いきますます');
    });
  });
}