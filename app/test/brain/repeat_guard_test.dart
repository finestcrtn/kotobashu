// Regression tests for Brain's repetition guard: the 1.2B local model anchors
// on its own previous assistant line (stored in history as raw JSON) and
// regurgitates it verbatim — observed live as the roleplay loop that kept
// repeating "Let's pick a fun roleplay!…" instead of starting the skit.
//
// The guard detects a near-verbatim repeat of an earlier speech and re-generates
// with an anti-repetition nudge + hotter temperature, so a repeated reply never
// reaches the user's TTS/subtitle untouched.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

/// Fake LLM client that plays back scripted raw replies in order (repeating the
/// last one once the list is exhausted), recording how many calls were made.
class _ScriptedClient extends LlmClient {
  _ScriptedClient(this.replies)
      : super(baseUrl: 'http://fake', streaming: false);
  final List<String> replies;
  int calls = 0;

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    final i = calls < replies.length ? calls : replies.length - 1;
    calls++;
    return replies[i];
  }
}

const _json = '{"reply": "%s", "suggested_reply": "sug"}';

void main() {
  group('repeat guard', () {
    test('re-generates a reply that repeats an earlier line', () async {
      final client = _ScriptedClient([
        '{"reply": "Let\'s pick a fun roleplay! I\'ll play the customer and '
            'you\'ll play the shopkeeper.", "suggested_reply": "go"}',
        '{"reply": "Let\'s pick a fun roleplay! I\'ll play the customer and '
            'you\'ll play the shopkeeper."}', // verbatim repeat of turn 1
        '{"reply": "Alright, let\'s dive into our roleplay now!", '
            '"suggested_reply": "Where do we start?"}',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');

      final t1 = await brain.send("let's roleplay a skit");
      expect(t1.speakText, contains('pick a fun roleplay'));
      expect(t1.repeatedThenCorrected, isFalse);

      // Turn 2 would have repeated turn 1 — the guard must catch it, retry
      // once, and deliver the fresh line instead.
      final t2 = await brain.send('ok, start');
      expect(t2.repeatedThenCorrected, isTrue);
      expect(t2.speakText, "Alright, let's dive into our roleplay now!");
      // 1 call for turn 1 + 1 for turn 2's initial reply + 1 corrective retry.
      expect(client.calls, 3);

      // The repeated raw reply never entered the session history — turn 1's
      // legit "pick a fun roleplay" line is there exactly once, and the
      // recorded assistant reply for turn 2 is the fresh line.
      final history = brain.messages;
      final contents = history.map((m) => m['content'] as String).toList();
      expect(
        contents.where((c) => c.contains('pick a fun roleplay')).length,
        1,
      );
      expect(
        contents.last,
        contains("Alright, let's dive into our roleplay now!"),
      );
      expect(
        contents.last,
        isNot(contains('pick a fun roleplay')),
      );
    });

    test('gives up gracefully (max 2 retries) instead of looping forever',
        () async {
      final client = _ScriptedClient([
        '{"reply": "stuck line one two three four five six"}',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      await brain.send('first');
      final t = await brain.send('second');
      expect(t.repeatedThenCorrected, isTrue);
      // turn1 + turn2 initial + 2 retries = 4, then it accepts and returns.
      expect(client.calls, 4);
      expect(t.speakText, isNotEmpty);
    });

    test('never flags a genuinely new reply', () async {
      final client = _ScriptedClient([
        '{"reply": "First line about the weather today."}',
        '{"reply": "A completely different reply about movies."}',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      await brain.send('hi');
      final t2 = await brain.send('what about movies?');
      expect(t2.repeatedThenCorrected, isFalse);
      expect(client.calls, 2); // both turns, no retry
    });

    test('catches a copy of the master prompt FORMAT example', () async {
      final client = _ScriptedClient([
        // A stall-copy of the example line that lives in master.md.
        '{"reply": "Hello, how do I say thanks in Japanese?", '
            '"suggested_reply": "What are other ways to say it?"}',
        '{"reply": "First line of an actual reply.", '
            '"suggested_reply": "Tell me more."}',
      ]);
      final brain = Brain(
        client: client,
        systemPrompt: 'Reply with JSON. Example: '
            '{"reply": "Hello, how do I say thanks in Japanese?", '
            '"suggested_reply": "What are other ways to say it?"}',
      );
      final t = await brain.send('what should I practice?');
      expect(t.repeatedThenCorrected, isTrue);
      expect(t.speakText, 'First line of an actual reply.');
      expect(client.calls, 2);
    });

    test('repeatedThenCorrected stays false when nothing repeats across the '
        'whole conversation', () async {
      final client = _ScriptedClient([
        '{"reply": "One"}',
        '{"reply": "Two"}',
        '{"reply": "Three"}',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      final t1 = await brain.send('a');
      final t2 = await brain.send('b');
      final t3 = await brain.send('c');
      expect(t1.repeatedThenCorrected, isFalse);
      expect(t2.repeatedThenCorrected, isFalse);
      expect(t3.repeatedThenCorrected, isFalse);
      expect(client.calls, 3);
    });

    test('unparseable raw text falls back to speech and is NOT flagged as a '
        'repeat (parser concern, not guard concern)', () async {
      final client = _ScriptedClient([
        'plain raw text with no json at all',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      final t = await brain.send('hi');
      expect(t.speakText, 'plain raw text with no json at all');
      expect(t.repeatedThenCorrected, isFalse);
    });
  });
}