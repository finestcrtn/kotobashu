// Compaction on the REAL send path: proves Brain.send() trims the history
// before the request leaves the app, using a deliberately tiny context window
// so the trigger is reachable with a handful of turns and no model.
//
// The scripted client records the exact message list it was handed, so the test
// asserts on what would actually have been SENT — not on internal state.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context_budget.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

/// Records every request and replies with a fixed line.
class _RecordingClient extends LlmClient {
  _RecordingClient() : super(model: 'm', streaming: false);

  final List<List<Map<String, dynamic>>> sent = [];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    sent.add(messages.map((m) => Map<String, dynamic>.from(m)).toList());
    return 'はい、わかりました。';
  }
}

void main() {
  test('send() compacts a long history and the request carries only the tail',
      () async {
    final client = _RecordingClient();
    final brain = Brain(client: client, systemPrompt: 'SYS')
      // A tiny window so ~8 short turns trip the threshold. The fixed cost is
      // the system prompt plus the reserved output, both counted by the brain.
      ..contextLimit = 220
      ..compactionThreshold = 0.8;

    for (var i = 0; i < 10; i++) {
      await brain.send('これは長い日本語のメッセージです $i');
    }

    // It must have fired at least once over 10 turns.
    expect(brain.messages.length, lessThan(20),
        reason: 'history was never compacted');

    final last = client.sent.last;
    final history = last.sublist(1); // drop the system prompt
    final totalTokens = history
        .map((m) => '${m['content']}'.length)
        .fold<int>(0, (a, b) => a + b);
    expect(totalTokens, lessThan(220 * 0.8),
        reason: 'the final request still sits above the compaction budget');
  });

  test('the system prompt always leads the request and is never compacted away',
      () async {
    final client = _RecordingClient();
    final brain = Brain(client: client, systemPrompt: 'SYS')
      ..contextLimit = 200
      ..compactionThreshold = 0.8;

    for (var i = 0; i < 8; i++) {
      await brain.send('メッセージ $i');
    }

    for (final req in client.sent) {
      expect(req.first['role'], 'system');
      expect(req.first['content'], 'SYS');
    }
  });

  test('a short conversation is never compacted', () async {
    final client = _RecordingClient();
    final brain = Brain(client: client, systemPrompt: 'SYS');

    await brain.send('こんにちは');
    await brain.send('ありがとう');

    // 2 turns → 4 session messages (user1, reply1, user2, reply2): nothing cut.
    expect(brain.messages.length, 4);
    // The request is built BEFORE this turn's reply is recorded, so it carries
    // system + 3 history messages = 4 as well.
    expect(client.sent.last.length, 4);
    expect(client.sent.last.last['role'], 'user');
  });

  test('default limits match the shipped constants', () {
    final brain = Brain(client: _RecordingClient());
    expect(brain.contextLimit, kLocalContextTokens);
    expect(brain.contextLimit, 8192);
    expect(brain.compactionThreshold, kCompactionThreshold);
  });
}
