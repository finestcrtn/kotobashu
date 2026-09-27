// Chat display names — cosmetic only, and safe in exactly that sense.
//
// The chat list used to show raw session ids (`s1790540932843`), which is noise
// to a human. It now shows `chat #N`, and the user can rename a chat with the
// pencil on its row. The rules that matter:
//
//   * the name is DISPLAY ONLY — the id stays the identity of the session
//     (switching, deleting, and which chat a launch reopens all still use it);
//   * renaming must not touch the turns, or the id, or the file's `updatedAt`.
//     Re-dating would silently change which chat the app reopens next time, and
//     dropping the turns would destroy the conversation.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

Future<String> tempRoot() async =>
    (await Directory.systemTemp.createTemp('kotoba_names_')).path;

void main() {
  late String root;
  late AppStorage storage;

  setUp(() async {
    root = await tempRoot();
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    final d = Directory(root);
    if (d.existsSync()) await d.delete(recursive: true);
  });

  Future<SessionStore> seed(String id, {int turns = 2}) async {
    final s = SessionStore(storage, id);
    await s.append(StoredTurn(role: 'user', text: 'こんにちは'));
    for (var i = 0; i < turns; i++) {
      await s.append(StoredTurn(
          role: 'assistant', text: '返答 $i', raw: '返答 $i'));
    }
    return s;
  }

  group('SessionStore.setName', () {
    test('stores the name and it survives a reload', () async {
      await seed('main');
      final s = SessionStore(storage, 'main');
      await s.load();
      await s.setName('Grammar practice');

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.name, 'Grammar practice');
      expect(back.id, 'main', reason: 'the id is never the name');
    });

    test('keeps every turn', () async {
      await seed('main', turns: 3);
      final s = SessionStore(storage, 'main');
      await s.load();
      final before = s.turns.length;

      await s.setName('Trip planning');

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.turns.length, before);
      expect(back.turns.first.text, 'こんにちは');
    });

    test('does NOT re-date the session', () async {
      // The dangerous one: bumping updatedAt would change which chat a launch
      // reopens, i.e. renaming chat #1 would silently steal "current" from the
      // chat you were actually in.
      final s = await seed('main');
      final datedAt = s.updatedAt;
      expect(datedAt, greaterThan(0), reason: 'append() must set the date');

      await s.setName('Renamed');

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.updatedAt, datedAt);
    });

    test('renaming a store that was never loaded does not wipe the turns',
        () async {
      // The footgun: save() writes the in-memory turn list, so saving from a
      // fresh store would replace the conversation with nothing.
      await seed('main', turns: 3);

      await SessionStore(storage, 'main').setName('Direct rename');

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.turns.length, 4, reason: '1 user + 3 assistant turns');
      expect(back.name, 'Direct rename');
    });

    test('an empty name clears the custom name (falls back to chat #N)',
        () async {
      await seed('main');
      final s = SessionStore(storage, 'main');
      await s.load();
      await s.setName('Something');
      expect(s.name, 'Something');

      await s.setName('   ');

      expect(s.name, isNull);
      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.name, isNull);
      expect(back.turns.length, 3, reason: 'clearing a name kept the chat');
    });

    test('trims surrounding whitespace', () async {
      await seed('main');
      final s = SessionStore(storage, 'main');
      await s.load();
      await s.setName('  Japanese  ');
      expect(s.name, 'Japanese');
    });

    test('the name survives later appends', () async {
      // save() rewrites the whole file, so a missing `name` field here would
      // silently drop the rename on the next message.
      await seed('main');
      final s = SessionStore(storage, 'main');
      await s.load();
      await s.setName('Kept');
      await s.append(StoredTurn(role: 'user', text: 'あとで'));

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.name, 'Kept');
      expect(back.turns.length, 4);
    });

    test('a name on one session never leaks into another', () async {
      await seed('main');
      await seed('other');
      await SessionStore(storage, 'main').setName('Mine');

      final other = SessionStore(storage, 'other');
      await other.load();
      expect(other.name, isNull);
    });

    test('an old transcript with no name field loads as unnamed', () async {
      await storage.writeJson(storage.sessionTranscript('legacy'), {
        'id': 'legacy',
        'updatedAt': 1000,
        'turns': [],
      });
      final s = SessionStore(storage, 'legacy');
      await s.load();
      expect(s.name, isNull);
    });
  });

  group('AppStorage.loadSessionNames', () {
    test('returns only the sessions that were renamed', () async {
      await seed('main');
      await seed('other');
      await seed('third');
      await SessionStore(storage, 'other').setName('Second one');
      await SessionStore(storage, 'third').setName('Third one');

      final names = await storage.loadSessionNames();

      expect(names, {'other': 'Second one', 'third': 'Third one'});
    });

    test('an empty name is not reported (so chat #N shows again)', () async {
      await seed('main');
      await SessionStore(storage, 'main').setName('Temp');
      await SessionStore(storage, 'main').setName('');

      expect(await storage.loadSessionNames(), isEmpty);
    });

    test('no sessions means no names', () async {
      expect(await storage.loadSessionNames(), isEmpty);
    });
  });
}
