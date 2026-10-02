// Undo: take back a message the user did not mean to send.
//
// The case is a message typed by accident, or transcribed wrongly by STT, which
// is already in the model's context and about to be answered.
//
// The risk is not the deletion, it is that THREE separate lists describe the same
// conversation and a partial revert is worse than no revert at all:
//
//   * `_messages`        the bubbles on screen
//   * `SessionStore`     the transcript on disk, so a reload agrees
//   * `Brain`            the model's context, plus a repeat guard derived from it
//
// These tests cover the two pieces that are testable without a live model: the
// rule for which message may be undone, and the transcript cut that undo performs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';
import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/features/chat/message.dart';

ChatMessage _user(String text, {int? turn}) =>
    ChatMessage(role: MessageRole.user, text: text)..turnIndex = turn;

ChatMessage _bot(String text, {int? turn}) =>
    ChatMessage(role: MessageRole.assistant, text: text)..turnIndex = turn;

void main() {
  group('canUndoMessage', () {
    test('the most recent user message is undoable', () {
      final m = [_bot('hi'), _user('hello', turn: 1), _bot('hi there', turn: 2)];
      expect(canUndoMessage(m, 1), isTrue);
    });

    test('undoable even when the app has already replied to it', () {
      // This is the whole point. The reply is the thing you want gone, and it is
      // already on screen.
      final m = [_user('helo', turn: 0), _bot('hello', turn: 1)];
      expect(canUndoMessage(m, 0), isTrue);
    });

    test('NOT an earlier user message -- that would be history editing', () {
      final m = [
        _user('first', turn: 0),
        _bot('reply', turn: 1),
        _user('second', turn: 2),
        _bot('reply', turn: 3),
      ];
      expect(canUndoMessage(m, 0), isFalse,
          reason: 'a later user message exists; undo forwards from there');
      expect(canUndoMessage(m, 2), isTrue);
    });

    test('never the app own messages', () {
      final m = [_user('hi', turn: 0), _bot('hello', turn: 1)];
      expect(canUndoMessage(m, 1), isFalse);
    });

    test('never a user message with no stored turn', () {
      // Nothing was persisted, so there is nothing to take back, and a button
      // that silently does nothing is worse than no button.
      final m = [_user('hi'), _bot('hello', turn: 0)];
      expect(canUndoMessage(m, 0), isFalse);
    });

    test('survives an out-of-range index', () {
      final m = [_user('hi', turn: 0)];
      expect(canUndoMessage(m, -1), isFalse);
      expect(canUndoMessage(m, 7), isFalse);
      expect(canUndoMessage(m, 1), isFalse);
    });
  });

  group('the transcript reference survives a rebuild', () {
    // The reported bug: the undo button showed while the model was working and
    // vanished the moment the reply arrived. It was not the button's condition
    // -- it was that the reply REBUILDS the user's bubble, to attach the
    // correction verdict, and the rebuild did not carry the transcript index
    // across. So undo had nothing to cut exactly when you most wanted it.
    test('a rebuilt copy of a user message is still undoable', () {
      final original = _user('helo', turn: 7);
      // What the correction pass does when the reply lands.
      final rebuilt = ChatMessage(
        role: MessageRole.user,
        text: original.text,
        correction: const UserCorrection(
            corrected: 'helo', explanations: [], hasMistakes: false),
        id: original.id,
        turnIndex: original.turnIndex,
      );
      expect(rebuilt.turnIndex, 7);
      expect(canUndoMessage([rebuilt, _bot('hello', turn: 8)], 0), isTrue);
    });

    test('a message loaded from the transcript carries its index', () {
      // The same field is what makes undo work at all after a restart. Without
      // it every bubble in a reopened session is un-undoable.
      final loaded = ChatMessage(
        role: MessageRole.user,
        text: 'hi',
        turnIndex: 0,
      );
      expect(canUndoMessage([loaded, _bot('hello', turn: 1)], 0), isTrue);
    });

    test('undo stays available once the app has replied', () {
      // The full sequence: message sent, reply arrives, correction attached.
      final sent = _user('helo', turn: 0);
      final afterReply = ChatMessage(
        role: MessageRole.user,
        text: sent.text,
        correction: const UserCorrection(
            corrected: 'helo', explanations: [], hasMistakes: false),
        id: sent.id,
        turnIndex: sent.turnIndex,
      );
      final list = [afterReply, _bot('hello', turn: 1)];
      expect(canUndoMessage(list, 0), isTrue,
          reason: 'right after the reply is the moment undo matters most');
    });
  });

  group('SessionStore.truncateFrom', () {
    late String root;
    late SessionStore store;
    setUp(() async {
      root = (await Directory.systemTemp.createTemp('kotoba_undo_')).path;
      final storage = AppStorage(root);
      await storage.init();
      store = SessionStore(storage, 's1');
      await store.load();
    });
    tearDown(() async {
      if (Directory(root).existsSync()) {
        await Directory(root).delete(recursive: true);
      }
    });
    Future<void> seed(int n) async {
      for (var i = 0; i < n; i++) {
        await store.append(StoredTurn(
          role: i.isEven ? 'user' : 'assistant',
          text: 'turn $i',
        ));
      }
    }

    test('drops the turn at the index and everything after it', () async {
      await seed(6);
      await store.truncateFrom(4);
      expect(store.turns.length, 4);
      expect(store.turns.last.text, 'turn 3');
    });

    test('can cut everything', () async {
      await seed(4);
      await store.truncateFrom(0);
      expect(store.turns, isEmpty);
    });

    test('an index past the end is a no-op, not a throw', () async {
      // Undo can be tapped twice, or a turn may have been trimmed by compaction
      // since the bubble was drawn. Neither may throw inside a tap handler.
      await seed(3);
      await store.truncateFrom(99);
      await store.truncateFrom(-1);
      expect(store.turns.length, 3);
    });

    test('the index is a TRANSCRIPT index, not a UI one', () async {
      // The two lists are not in lockstep: a roleplay initiation stores a turn it
      // never shows as a bubble. Counting UI positions would cut the transcript
      // one turn too early and delete a message that is still on screen.
      await store.append(
          StoredTurn(role: 'user', text: 'hidden roleplay turn'));
      await seed(4); // turn 0..3, at transcript indices 1..4
      expect(store.turns.length, 5);

      // The third visible bubble (UI index 2) is 'turn 2', which sits at
      // transcript index 3 because the hidden turn occupies 0.
      final turn2Index = store.turns.indexWhere((t) => t.text == 'turn 2');
      expect(turn2Index, 3);

      await store.truncateFrom(turn2Index);
      expect(store.turns.map((t) => t.text).toList(),
          ['hidden roleplay turn', 'turn 0', 'turn 1']);

      // What counting UI positions would have produced instead: one turn too
      // few, with 'turn 1' destroyed while its bubble is still on screen.
      expect(store.turns.length, 3);
      expect(store.turns.any((t) => t.text == 'turn 1'), isTrue);
    });

    test('a reload agrees with what undo left behind', () async {
      // The point of writing the transcript at all: the next launch must not
      // resurrect the undone turn.
      await seed(6);
      await store.truncateFrom(2);
      final reopened = SessionStore(AppStorage(root), 's1');
      await reopened.load();
      expect(reopened.turns.map((t) => t.text).toList(), ['turn 0', 'turn 1']);
    });
  });
}
