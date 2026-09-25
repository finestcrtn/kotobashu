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
}