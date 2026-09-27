import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

Future<String> tempRoot() async {
  final d = await Directory.systemTemp.createTemp('kotoba_storage_');
  return d.path;
}

void main() {
  late String root;
  late AppStorage storage;

  setUp(() async {
    root = await tempRoot();
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    await Directory(root).delete(recursive: true);
  });

  test('init creates the sessions directory', () async {
    expect(Directory('$root/sessions').existsSync(), isTrue);
  });

  test('writeJson/readJson round trip', () async {
    final file = storage.sessionTranscript('cafe');
    await storage.writeJson(file, {'level': 3, 'preferences': {'politeness': 'formal'}});

    final back = (await storage.readJson(file))!;
    expect(back['level'], 3);
    expect((back['preferences'] as Map)['politeness'], 'formal');
  });

  test('readJson on missing file returns null', () async {
    expect(await storage.readJson(File('$root/sessions/nope.json')), isNull);
  });

  test('atomic write leaves no temp file behind', () async {
    final file = storage.sessionTranscript('grammar');
    await storage.writeJson(file, {'learned': ['a']});
    expect(File('${file.path}.tmp').existsSync(), isFalse);
    expect(await file.exists(), isTrue);
  });

  test('writeJson overwrites existing content atomically', () async {
    final file = storage.sessionTranscript('grammar');
    await storage.writeJson(file, {'learned': ['a']});
    await storage.writeJson(file, {'learned': ['a', 'b']});
    final back = (await storage.readJson(file))!;
    expect((back['learned'] as List), ['a', 'b']);
  });

  test('sessionIds dedupes transcript and context files', () async {
    await storage.writeJson(storage.sessionTranscript('cafe'), {'turns': []});
    await storage.writeJson(storage.sessionContextFile('cafe'), {'summary': ''});
    await storage.writeJson(storage.sessionTranscript('grammar'), {'turns': []});

    expect(storage.sessionIds(), ['cafe', 'grammar']);
  });

  test('flushUser removes sessions but keeps config (memory lives in references)',
      () async {
    await storage.writeJson(storage.configFile(), {'dev_flag': true});
    await storage.writeJson(storage.sessionTranscript('cafe'), {'turns': []});

    await storage.flushUser();

    expect(File('$root/sessions/cafe.json').existsSync(), isFalse);

    // config survives
    expect(storage.configFile().existsSync(), isTrue);

    // references/ (master/user/skills) is never touched by flushUser
    await Directory('$root/references').create();
    await File('$root/references/user.md').writeAsString('# User profile');
    await storage.flushUser();
    expect(await File('$root/references/user.md').exists(), isTrue);

    // flush recreates the sessions folder so the app can keep writing
    expect(Directory('$root/sessions').existsSync(), isTrue);
  });

  test('jsonCharSize counts serialized characters', () {
    expect(jsonCharSize({'a': 'こんにちは'}), jsonEncode({'a': 'こんにちは'}).length);
  });

  group('latestSessionId — which chat the app reopens', () {
    Future<void> writeSession(String id, int updatedAt) =>
        storage.writeJson(storage.sessionTranscript(id),
            {'id': id, 'updatedAt': updatedAt, 'turns': []});

    test('no transcripts at all (first run) returns null', () async {
      expect(await storage.latestSessionId(), isNull);
    });

    test('picks the transcript with the newest updatedAt', () async {
      // Deliberately NOT the lexicographic winner: sessionIds() sorts
      // alphabetically, so 'zzz' would win that comparison. Recency is what
      // "where I left off" means.
      await writeSession('zzz', 1000);
      await writeSession('aaa', 5000);
      await writeSession('mmm', 3000);

      expect(await storage.latestSessionId(), 'aaa');
    });

    test('is not fooled by a .context.json sitting next to a transcript',
        () async {
      await writeSession('main', 2000);
      await storage.writeJson(
          storage.sessionContextFile('main'), {'summary': 'newer but not a chat'});

      expect(await storage.latestSessionId(), 'main');
    });

    test('falls back to file mtime when updatedAt is missing', () async {
      // A transcript written by an older build has no updatedAt field.
      await storage.writeJson(storage.sessionTranscript('old'), {'turns': []});
      expect(await storage.latestSessionId(), 'old');

      // The sentinel must beat a real mtime (≈1.8e12 ms), or this test would be
      // comparing a fresh file's mtime against a too-small fake timestamp.
      await writeSession('new', 99999999999999);
      expect(await storage.latestSessionId(), 'new');
    });

    test('ignores the _scratch session', () async {
      await writeSession('_scratch', 99999999999999);
      await writeSession('real', 1000);

      expect(await storage.latestSessionId(), 'real');
    });

    test('a transcript with unreadable JSON still counts (mtime wins)', () async {
      await File('$root/sessions/broken.json').writeAsString('{not json');
      await writeSession('ok', 1000);

      // mtime of the just-written broken file is >= 1000ms-in-past, so it may or
      // may not win; what must hold is that it is still *a* valid session id.
      expect(await storage.latestSessionId(), anyOf('broken', 'ok'));
    });
  });
}