// The user bubble must show what the user SAID, while the model still receives
// the generated roleplay instruction.
//
// The problem this pins: when the user approved a scenario ("yes") or proposed
// their own, the app inserted the generated roleplay *initiator* as the user
// message. So the user typed one thing and a long instruction they never wrote
// appeared in their own bubble.
//
// The fix must not weaken the model's memory. A single field is not enough, so
// `StoredTurn` carries both halves, mirroring the assistant turn's existing
// `raw` (display text vs what the model actually saw):
//   * `text`         — the bubble
//   * `contextText`  — what the model gets, when it differs
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

const _initiator =
    "let's roleplay in japanese. setting: cafe. you are the barista, i am the "
    'customer. you start now.';

void main() {
  group('userTurnText — the rule _sendText applies', () {
    test('an ordinary turn stores one field only', () {
      // Keeping ordinary transcripts byte-identical to before this feature.
      final t = userTurnText(sent: '  やあ  ', display: '  やあ  ');
      expect(t.text, 'やあ');
      expect(t.contextText, isNull);
    });

    test('a roleplay initiator stores both halves', () {
      final t = userTurnText(sent: _initiator, display: 'yes');
      expect(t.text, 'yes', reason: 'the bubble shows what the user typed');
      expect(t.contextText, _initiator,
          reason: 'the model gets the generated instruction');
    });

    test('a user proposal also stores both halves', () {
      final t = userTurnText(
        sent: _initiator,
        display: 'how about a barber shop instead',
      );
      expect(t.text, 'how about a barber shop instead');
      expect(t.contextText, _initiator);
    });

    test('the compared values are trimmed, so spacing never splits a turn', () {
      final t = userTurnText(sent: ' $_initiator ', display: ' yes ');
      expect(t.text, 'yes');
      expect(t.contextText, _initiator);
    });
  });

  late String root;
  late AppStorage storage;

  setUp(() async {
    root = (await Directory.systemTemp.createTemp('kotoba_display_')).path;
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    final d = Directory(root);
    if (d.existsSync()) await d.delete(recursive: true);
  });

  group('a turn can display one text and send another', () {
    test('the model context prefers contextText, the bubble keeps text', () {
      final turn = StoredTurn(
        role: 'user',
        text: 'yes',
        contextText: _initiator,
      );

      // What the model is given…
      expect(contextFromTurns([turn]).single['content'], _initiator);
      // …and what the user is shown.
      expect(turn.text, 'yes');
    });

    test('an ordinary turn has no contextText and behaves as before', () {
      final turn = StoredTurn(role: 'user', text: ' inventories  ');
      expect(turn.contextText, isNull);
      expect(contextFromTurns([turn]).single['content'], 'inventories');
    });

    test('survives a save/load round trip', () async {
      final s = SessionStore(storage, 'main');
      await s.append(StoredTurn(
        role: 'user',
        text: 'yes',
        contextText: _initiator,
      ));

      final back = SessionStore(storage, 'main');
      await back.load();
      final turn = back.turns.single;

      expect(turn.text, 'yes', reason: 'the bubble text round-trips');
      expect(turn.contextText, _initiator);
      expect(back.contextMessages.single['content'], _initiator);
    });

    test('is omitted from the file when the two agree', () async {
      // Keeps ordinary transcripts byte-identical to before this feature.
      final s = SessionStore(storage, 'main');
      await s.append(StoredTurn(role: 'user', text: 'やあ'));

      final json = await storage.readJson(storage.sessionTranscript('main'));
      final turn = (json!['turns'] as List).single as Map;
      expect(turn.containsKey('context_text'), isFalse);
    });

    test('a legacy transcript with no context_text still loads', () async {
      await storage.writeJson(storage.sessionTranscript('old'), {
        'id': 'old',
        'updatedAt': 1,
        'turns': [
          {'role': 'user', 'text': 'やあ', 'ts': 1},
        ],
      });
      final s = SessionStore(storage, 'old');
      await s.load();
      expect(s.turns.single.contextText, isNull);
      expect(s.contextMessages.single['content'], 'やあ');
    });

    test('a user proposing their own setting keeps both halves too', () {
      // Not just the "yes" case: the app generated an initiator from THEIR
      // proposal, and they must see their own words.
      final turn = StoredTurn(
        role: 'user',
        text: 'how about a barber shop instead',
        contextText: _initiator,
      );
      expect(contextFromTurns([turn]).single['content'], _initiator);
      expect(turn.text, 'how about a barber shop instead');
    });

    test('contextText never applies to an assistant turn', () {
      // Assistant turns are governed by `raw`; a stray contextText must not
      // hijack them. (A user turn first — a lone assistant turn is a leading
      // one and is dropped by design.)
      final ctx = contextFromTurns([
        StoredTurn(role: 'user', text: 'やあ'),
        StoredTurn(
          role: 'assistant',
          text: 'こんにちは',
          raw: 'こんにちは',
          contextText: 'SHOULD BE IGNORED',
        ),
      ]);

      expect(ctx.last['content'], 'こんにちは');
    });

    test('a merged trailing user turn keeps the model side', () {
      // An unanswered initiator (app closed mid-turn) followed by a real
      // message: the merge must not silently drop the roleplay instruction the
      // model was given.
      final ctx = contextFromTurns([
        StoredTurn(role: 'user', text: 'ねえ'),
        StoredTurn(role: 'user', text: 'yes', contextText: _initiator),
      ]);

      expect(ctx.length, 1, reason: 'merged to preserve alternation');
      expect(ctx.single['content'], contains(_initiator));
      expect(ctx.single['content'], contains('ねえ'));
    });
  });
}
