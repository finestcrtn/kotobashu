import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/tools/brain_tool.dart';

class FakeClient extends LlmClient {
  FakeClient() : super(baseUrl: 'http://fake');
  final List<List<Map<String, dynamic>>> calls = [];
  List<ChatStep> steps = const [];
  int _i = 0;

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    calls.add(messages);
    final idx = steps.length <= 1 ? 0 : _i.clamp(0, steps.length - 1);
    _i++;
    final step = steps[idx];
    if (step.text.isNotEmpty && onText != null) onText(step.text);
    return step;
  }

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    return 'bare';
  }

  @override
  Stream<String> chatCompletionStream({
    required List<Map<String, dynamic>> messages,
    String? modelOverride,
  }) async* {
    calls.add(messages);
    yield 'bare';
  }
}

class _ThrowingClient extends FakeClient {
  int throwFirstNCalls = 0;

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    calls.add(messages);
    if (calls.length <= throwFirstNCalls) {
      throw ProviderError(500, 'boom');
    }
    const step = ChatStep(text: 'こんにちは', toolCalls: []);
    if (onText != null) onText(step.text);
    return step;
  }
}

/// Streams a reply in awkward [deltas] (e.g. splitting `</speech>` into
/// `</`, `spe`, `ech>`) to prove the streamed window never leaks marker text.
class _ChunkedClient extends FakeClient {
  _ChunkedClient(this.deltas);
  final List<String> deltas;

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    calls.add(messages);
    for (final d in deltas) {
      onText?.call(d);
    }
    return ChatStep(
      text: deltas.join(),
      toolCalls: const [],
    );
  }
}

class _InfoTool extends BrainTool {
  @override
  String get name => 'lookup_grammar';
  @override
  String get description => 'look up a grammar point';
  @override
  bool get waitForResult => true;
  @override
  Map<String, dynamic> get parameters => const {'type': 'object'};

  final List<String> executed = [];

  @override
  Future<BrainToolResult> execute(Map<String, dynamic> arguments) async {
    executed.add(arguments.toString());
    return BrainToolResult(modelReply: 'RESULT: ${arguments['q']}');
  }
}

class _SideTool extends BrainTool {
  @override
  String get name => 'save_note';
  @override
  String get description => 'save a note';
  @override
  bool get waitForResult => false;
  @override
  Map<String, dynamic> get parameters => const {'type': 'object'};

  final List<String> executed = [];

  @override
  Future<BrainToolResult> execute(Map<String, dynamic> arguments) async {
    executed.add(arguments.toString());
    return const BrainToolResult(modelReply: 'ok');
  }
}

void main() {
  group('Brain', () {
    test('default system prompt is the master prompt', () async {
      final client = FakeClient()..steps = [const ChatStep(text: 'こんにちは', toolCalls: [])];
      final brain = Brain(client: client);

      await brain.send('こんにちは');

      final sent = client.calls.single;
      expect(sent.first['role'], 'system');
      final content = sent.first['content'] as String;
      expect(content, contains('You are Kotobashu'));
      expect(content, contains('OUTPUT CONTRACT'));
      expect(content, contains('"reply"'));
      // Tool rules are imperative, not discouraging.
      expect(content, isNot(contains('only when you truly need it')));
      expect(content, isNot(contains('Otherwise just reply immediately')));
      expect(content, contains('you MUST read that file'));
      expect(content, contains('you MUST call it in the same message'));
      // Suggested replies are the USER's lines.
      expect(content, contains('suggested_replies'));
    });

    test('wire format: speaks only the <speech> block, metadata parsed, '
        'raw json stored in history', () async {
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: '<speech>いいね！外で食べたいね。</speech>\n'
              '<json>{"has_correction":true,"user_mistake":"そとでたべたい",'
              '"better_phrase":"外で食べたい！","explanation":"外 is natural.",'
              '"suggested_replies":["うん、行こう！","紅茶がいいな"],'
              '"progress_topic":"eating_out"}</json>', toolCalls: []),
        ];
      final brain = Brain(client: client);
      final speaks = <String>[];

      final turn = await brain.send('そとでたべたい', onSpeak: speaks.add);

      // The spoken reply is exactly the speech block.
      expect(turn.speakText, 'いいね！外で食べたいね。');
      // Only the speech block reached onSpeak — never the json.
      expect(speaks, ['いいね！外で食べたいね。']);
      expect(speaks.single, isNot(contains('has_correction')));
      // Metadata parsed and carried on the turn.
      expect(turn.hasCorrection, isTrue);
      expect(turn.userMistake, 'そとでたべたい');
      expect(turn.betterPhrase, '外で食べたい！');
      expect(turn.suggestedReplies, ['うん、行こう！', '紅茶がいいな']);
      expect(turn.progressTopic, 'eating_out');
      // History records the raw wire output, not just the spoken text.
      expect(brain.messages.last['content'], contains('<speech>'));
      expect(brain.messages.last['content'], contains('"progress_topic"'));
    });

    test('wire format: end_of_scene and info turns are carried on the turn',
        () async {
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: '<speech>itemは「つまらない」の意味だよ。</speech>\n'
              '<json>{"turn_type":"info","end_of_scene":false,'
              '"suggested_replies":[],"progress_topic":null}</json>', toolCalls: []),
        ];
      final brain = Brain(client: client);
      final turn = await brain.send('itemって何？');
      expect(turn.turnType, 'info');
      expect(turn.endOfScene, isFalse);
      expect(turn.suggestedReplies, isEmpty);
      expect(turn.speakText, contains('つまらない'));
    });

    test('fast path: text-only step is the reply; tools untouched', () async {
      final info = _InfoTool();
      final side = _SideTool();
      final client = FakeClient()
        ..steps = [const ChatStep(text: 'おはようございます。', toolCalls: [])];
      final brain = Brain(client: client, tools: [info, side]);

      final turn = await brain.send('おはよう');

      expect(turn.speakText, 'おはようございます。');
      expect(client.calls, hasLength(1));
      expect(info.executed, isEmpty);
      expect(side.executed, isEmpty);
    });

    test('preload is folded into the first request only, history stays clean',
        () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: 'ok', toolCalls: [])];
      final brain = Brain(client: client);
      const preload = '<triggered-reference file="memes.json">\nbody\n'
          '</triggered-reference>';

      await brain.send('zebra', preload: preload);

      final sent = client.calls.single.last;
      expect(sent['content'], '$preload\n\nzebra');
      // Persisted history must NOT retain the preloaded block.
      expect(brain.messages.first, {'role': 'user', 'content': 'zebra'});
    });

    test('streams growing text through onSpeak', () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: 'こんにちは', toolCalls: [])];
      final brain = Brain(client: client);

      final speaks = <String>[];
      await brain.send('hi', onSpeak: speaks.add);

      expect(speaks, ['こんにちは']);
    });

    test(
        'a close tag split across stream deltas never leaks into spoken '
        'text (no <speech> fragments)', () async {
      // The model streams `</speech>` as `</` + `spe` + `ech>`.
      final client = _ChunkedClient([
        '<speech>こんにちは。',
        '今日はどうですか？',
        '</',
        'spe',
        'ech>',
        '<json>{"has_correction":false}</json>',
      ]);
      final brain = Brain(client: client);

      final speaks = <String>[];
      final turn = await brain.send('hi', onSpeak: speaks.add);

      for (final s in speaks) {
        expect(s.contains('<'), isFalse, reason: '«$s»');
        expect(s.contains('>'), isFalse, reason: '«$s»');
        expect(s.contains('spe'), isFalse,
            reason: 'partial marker chars must not reach the speaker «$s»');
      }
      expect(speaks.last, 'こんにちは。今日はどうですか？');
      expect(turn.speakText, 'こんにちは。今日はどうですか？');
    });

    test('informational tool loops once until a text step arrives', () async {
      final info = _InfoTool();
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: '', toolCalls: [
            ChatToolCall(id: 'c1', name: 'lookup_grammar', arguments: '{"q":"particles"}'),
          ]),
          const ChatStep(text: '「は」marks the topic.', toolCalls: []),
        ];
      final brain = Brain(client: client, tools: [info]);

      final turn = await brain.send('how does は work?');

      expect(turn.speakText, '「は」marks the topic.');
      expect(info.executed, hasLength(1));
      expect(client.calls, hasLength(2));
      // The follow-up request carried the tool result back to the model.
      final secondCall = client.calls[1];
      final roles = secondCall.map((m) => m['role']).toList();
      expect(roles, ['system', 'user', 'assistant', 'tool']);
      // After the turn, the session holds the full valid sequence.
      expect(brain.messages.map((m) => m['role']).toList(),
          ['user', 'assistant', 'tool', 'assistant']);
    });

    test('side-effect tool runs without a follow-up call', () async {
      final side = _SideTool();
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: 'Noted! いいね。', toolCalls: [
            ChatToolCall(id: 's1', name: 'save_note', arguments: '{"note":"x"}'),
          ]),
        ];
      final brain = Brain(client: client, tools: [side]);

      final turn = await brain.send('hello');

      expect(turn.speakText, 'Noted! いいね。');
      expect(side.executed, hasLength(1));
      // One single-round-trip turn; the side-effect needed no follow-up.
      expect(client.calls, hasLength(1));
      // History stays well-formed for the next request.
      expect(brain.messages.map((m) => m['role']).toList(),
          ['user', 'assistant', 'tool', 'assistant']);
    });

    test('loop cap is enforced with SorryError', () async {
      final info = _InfoTool();
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: '', toolCalls: [
            ChatToolCall(id: 'c1', name: 'lookup_grammar', arguments: '{"q":"x"}'),
          ]),
        ];
      final brain = Brain(client: client, tools: [info]);

      await expectLater(brain.send('hi'), throwsA(isA<SorryError>()));
      expect(client.calls, hasLength(Brain.maxSteps));
    });

    test('empty reply is rejected with SorryError', () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: '', toolCalls: [])];
      final brain = Brain(client: client);

      await expectLater(brain.send('hi'), throwsA(isA<SorryError>()));
    });

    test('failed turn leaves zero trace (user message rolled back)',
        () async {
      final client = _ThrowingClient()
        ..throwFirstNCalls = 1;
      final brain = Brain(client: client);

      await expectLater(
        brain.send('hello'),
        throwsA(isA<ProviderError>()),
      );
      // The failed user message must NOT accumulate in history.
      expect(brain.messages, isEmpty);

      // A later successful turn starts completely fresh.
      await brain.send('again');
      expect(client.calls.last.map((m) => m['role']).toList(),
          ['system', 'user']);
    });

    test('loop-cap SorryError rolls back tool-call artifacts', () async {
      final info = _InfoTool();
      final client = FakeClient()
        ..steps = [
          const ChatStep(text: '', toolCalls: [
            ChatToolCall(id: 'c1', name: 'lookup_grammar', arguments: '{"q":"x"}'),
          ]),
        ];
      final brain = Brain(client: client, tools: [info]);

      await expectLater(brain.send('hi'), throwsA(isA<SorryError>()));

      // No user message and no orphaned tool pair survive the failure.
      expect(brain.messages, isEmpty);
    });

    test('send keeps conversation history across turns', () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: 'こんにちは', toolCalls: [])];
      final brain = Brain(client: client);

      await brain.send('first');
      await brain.send('second');

      expect(client.calls, hasLength(2));
      final sent = client.calls[1];
      expect(sent.map((m) => m['role']).toList(),
          ['system', 'user', 'assistant', 'user']);
    });

    test('reset clears the session but keeps the client + tools', () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: 'はい', toolCalls: [])];
      final brain = Brain(client: client);

      await brain.send('hi');
      brain.reset();
      expect(brain.messages, isEmpty);
    });

    test('sendBare streams raw text with no marking requirement', () async {
      final client = FakeClient()
        ..steps = [const ChatStep(text: '', toolCalls: [])];
      final brain = Brain(client: client);

      final raw = await brain.sendBare('hello');
      expect(raw, 'bare');
    });
  });

  group('sanitizeSpeech', () {
    test('strips markdown and emojis, keeps sentence punctuation', () {
      expect(sanitizeSpeech('**こんにちは！** 😀'), 'こんにちは！');
      expect(sanitizeSpeech('Hello *world*'), 'Hello world');
      expect(sanitizeSpeech('Note\n\n# next line'), 'Note next line');
    });

    test('squashes whitespace and trims', () {
      expect(sanitizeSpeech('  a   b\n\t c  '), 'a b c');
    });

    test('leaves a clean spoken sentence untouched', () {
      const clean = '今日はいい天気ですね。';
      expect(sanitizeSpeech(clean), clean);
    });
  });
}