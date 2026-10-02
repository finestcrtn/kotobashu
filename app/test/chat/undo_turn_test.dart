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

  group('cutFrom is synchronous and separate from the write', () {
    // The reported bug, in the shape it actually took: undo removed the bubble
    // and cut the transcript, but the MODEL still had the message, so the next
    // reply answered it. The live context was gated behind a disk write that did
    // not come back in time.
    //
    // So the cut must not await anything, and the context must be rebuilt from the
    // cut rather than sliced by index -- `contextFromTurns` is not one-to-one,
    // it merges consecutive same-role turns and drops a leading assistant run.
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

    test('cutFrom returns synchronously and leaves the list cut', () {
      for (var i = 0; i < 6; i++) {
        store.turns.add(StoredTurn(
            role: i.isEven ? 'user' : 'assistant', text: 'turn $i'));
      }
      final dropped = store.cutFrom(2);
      expect(dropped, 4);
      expect(store.turns.map((t) => t.text).toList(), ['turn 0', 'turn 1']);
    });

    test('the context reflects the cut immediately', () {
      // No await in between: this is the property the undo path depends on.
      // Shaped like the reported session: an exchange, then the message that was
      // undone, then what came after it.
      store.turns.addAll([
        StoredTurn(role: 'user', text: 'hi'),
        StoredTurn(role: 'assistant', text: 'hey'),
        StoredTurn(role: 'user', text: 'played football'),
        StoredTurn(role: 'assistant', text: 'nice'),
        StoredTurn(role: 'user', text: 'you?'),
        StoredTurn(role: 'assistant', text: 'me too'),
      ]);
      store.cutFrom(2);
      final context = store.contextMessages;
      expect(context.any((m) => '${m['content']}'.contains('football')),
          isFalse,
          reason: 'the removed message must not reach the model');
      expect(context.any((m) => '${m['content']}'.contains('you?')), isFalse);
      expect(context.any((m) => '${m['content']}'.contains('hey')), isTrue,
          reason: 'everything BEFORE the cut survives');
    });

    test('consecutive same-role turns are merged, so index slicing would be wrong',
        () {
      // The reason the context is REBUILT rather than sliced: four turns can
      // become three messages, and a leading assistant run is dropped entirely.
      store.turns.addAll([
        StoredTurn(role: 'user', text: 'one'),
        StoredTurn(role: 'user', text: 'two'),
        StoredTurn(role: 'assistant', text: 'three'),
      ]);
      final before = store.contextMessages.length;
      store.cutFrom(1);
      final after = store.contextMessages.length;
      expect(before, isNot(after));
      expect(after, 1);
      expect('${after == before}', 'false');
    });

    test('an out-of-range index changes nothing', () {
      store.turns.addAll([
        StoredTurn(role: 'user', text: 'a'),
        StoredTurn(role: 'assistant', text: 'b'),
      ]);
      expect(store.cutFrom(99), 0);
      expect(store.cutFrom(-1), 0);
      expect(store.turns.length, 2);
    });

    test('truncateFrom still cuts and persists, for callers that want both', () async {
      for (var i = 0; i < 6; i++) {
        await store.append(
            StoredTurn(role: i.isEven ? 'user' : 'assistant', text: 'turn $i'));
      }
      await store.truncateFrom(4);
      final reopened = SessionStore(AppStorage(root), 's1');
      await reopened.load();
      expect(reopened.turns.length, 4);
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
      await seed(3);
      await store.truncateFrom(99);
      await store.truncateFrom(-1);
      expect(store.turns.length, 3);
    });

    test('the index is a TRANSCRIPT index, not a UI one', () async {
      await store.append(
          StoredTurn(role: 'user', text: 'hidden roleplay turn'));
      await seed(4);
      final turn2Index = store.turns.indexWhere((t) => t.text == 'turn 2');
      expect(turn2Index, 3);
      await store.truncateFrom(turn2Index);
      expect(store.turns.map((t) => t.text).toList(),
          ['hidden roleplay turn', 'turn 0', 'turn 1']);
    });

    test('a reload agrees with what undo left behind', () async {
      await seed(6);
      await store.truncateFrom(2);
      final reopened = SessionStore(AppStorage(root), 's1');
      await reopened.load();
      expect(reopened.turns.map((t) => t.text).toList(), ['turn 0', 'turn 1']);
    });
  });
}
