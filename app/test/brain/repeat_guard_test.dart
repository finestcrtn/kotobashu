// Regression tests for Brain's repetition guard: the local model anchors on
// its own previous assistant line and regurgitates it verbatim — observed live
// as a roleplay loop that kept repeating "Let's pick a fun roleplay!..." instead
// of starting the skit.
//
// Since the Phase 9 pure-text pipeline the raw model output IS the speech:
// there is no JSON wire format. Scripted replies below are therefore plain
// text, exactly like the model's real output, so these tests actually exercise
// the guard instead of comparing against a retired envelope.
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

void main() {
  group('repeat guard', () {
    test('re-generates a reply that repeats an earlier line', () async {
      const first =
          "Let's pick a fun roleplay! I'll play the customer and "
          "you'll play the shopkeeper.";
      final client = _ScriptedClient([
        first,
        first, // verbatim repeat of turn 1
        "Alright, let's dive into our roleplay now!",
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
      // legit line is there exactly once, and turn 2's recorded reply is the
      // fresh one.
      final contents = brain.messages
          .map((m) => m['content'] as String)
          .toList();
      expect(
        contents.where((c) => c.contains('pick a fun roleplay')).length,
        1,
      );
      expect(
        contents.last,
        contains("Alright, let's dive into our roleplay now!"),
      );
      expect(contents.last, isNot(contains('pick a fun roleplay')));
    });

    test(
      'gives up gracefully (max 2 retries) instead of looping forever',
      () async {
        final client = _ScriptedClient([
          'stuck line one two three four five six',
        ]);
        final brain = Brain(client: client, systemPrompt: 'SYS');
        await brain.send('first');
        final t = await brain.send('second');
        expect(t.repeatedThenCorrected, isTrue);
        // turn1 + turn2 initial + 2 retries = 4, then it accepts and returns.
        expect(client.calls, 4);
        expect(t.speakText, isNotEmpty);
      },
    );

    test('never flags a genuinely new reply', () async {
      final client = _ScriptedClient([
        'First line about the weather today.',
        'A completely different reply about movies.',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      await brain.send('hi');
      final t2 = await brain.send('what about movies?');
      expect(t2.repeatedThenCorrected, isFalse);
      expect(client.calls, 2); // both turns, no retry
    });

    test('repeatedThenCorrected stays false when nothing repeats across the '
        'whole conversation', () async {
      final client = _ScriptedClient(['One', 'Two', 'Three']);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      final t1 = await brain.send('a');
      final t2 = await brain.send('b');
      final t3 = await brain.send('c');
      expect(t1.repeatedThenCorrected, isFalse);
      expect(t2.repeatedThenCorrected, isFalse);
      expect(t3.repeatedThenCorrected, isFalse);
      expect(client.calls, 3);
    });

    test('raw text is spoken as-is and is NOT flagged as a repeat', () async {
      final client = _ScriptedClient([
        'plain raw text with no envelope at all',
      ]);
      final brain = Brain(client: client, systemPrompt: 'SYS');
      final t = await brain.send('hi');
      expect(t.speakText, 'plain raw text with no envelope at all');
      expect(t.repeatedThenCorrected, isFalse);
    });
  });
}
