import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/warmup.dart';

class _RecordingClient extends LlmClient {
  _RecordingClient() : super(baseUrl: 'http://fake');
  final List<List<Map<String, dynamic>>> completionCalls = [];
  int stepCalls = 0;
  bool fail = false;

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    completionCalls.add(messages);
    if (fail) throw ProviderError(500, 'warmup boom');
    return 'ok';
  }

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    stepCalls++;
    return const ChatStep(text: 'no', toolCalls: []);
  }
}

void main() {
  group('warmupBrain', () {
    test('sends the real system prompt + a tiny probe, non-streaming', () async {
      final client = _RecordingClient();
      final ok = await warmupBrain(client, 'SYSTEM-PROMPT-42');

      expect(ok, isTrue);
      expect(client.completionCalls, hasLength(1));
      final msgs = client.completionCalls.single;
      expect(msgs, hasLength(2));
      expect(msgs[0]['role'], 'system');
      expect(msgs[0]['content'], 'SYSTEM-PROMPT-42');
      expect(msgs[1]['role'], 'user');
      expect((msgs[1]['content'] as String).length, lessThanOrEqualTo(20));
      // A warmup only ever touches the raw chat endpoint.
      expect(client.stepCalls, 0);
    });

    test('never touches the chat session (no step calls, no session writes)',
        () async {
      final client = _RecordingClient();
      await warmupBrain(client, 'S');
      expect(client.stepCalls, 0);
    });

    test('a failure is swallowed and reported as not-warmed', () async {
      final client = _RecordingClient()..fail = true;
      expect(await warmupBrain(client, 'S'), isFalse);
      expect(client.completionCalls, hasLength(1));
    });
  });
}