// "Reset everything" has to actually reset everything it claims, and has to leave
// alone the one thing that would cost the user five gigabytes.
//
// Both halves are pinned here, because both have been wrong:
//
//  - It did not clear the mistakes bank or the review cards, so pressing it and
//    seeing the same deck due made the reset look broken.
//  - "Reset everything" reads like it should delete downloaded models too. It
//    must not: the user paid for those bytes in time and disk space.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';
import 'package:kotoba/src/features/chat/mistake_store.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';

void main() {
  late Directory tmp;
  late AppStorage storage;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('kotoba_reset');
    storage = AppStorage('${tmp.path}/data');
    await storage.init();
    await storage.writeJson(storage.sessionTranscript('one'), {'turns': []});
    await storage.writeJson(storage.sessionTranscript('two'), {'turns': []});
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('flushUser deletes every conversation', () async {
    expect(storage.sessionIds(), hasLength(2));
    await storage.flushUser();
    expect(storage.sessionIds(), isEmpty);
    // And storage is usable afterwards — the next save must not fail on a
    // deleted directory, which is what "reset then keep using the app" means.
    await storage.writeJson(storage.sessionTranscript('again'), {'turns': []});
    // `sessionIds` strips the .json suffix; ids are bare.
    expect(storage.sessionIds(), ['again']);
  });

  test('flushUser leaves everything outside sessions/ alone', () async {
    // Models, references and dictionaries all live outside `sessions/`, and a
    // reset must not touch them.
    final keep = Directory('${tmp.path}/data/models/llm')
      ..createSync(recursive: true);
    final gguf = File('${keep.path}/model.gguf')..writeAsBytesSync([1, 2, 3]);
    final refs = Directory('${tmp.path}/data/references/ru-en')
      ..createSync(recursive: true);
    File('${refs.path}/master.md').writeAsStringSync('prompt');

    await storage.flushUser();

    expect(gguf.existsSync(), isTrue,
        reason: 'downloaded models are NOT user data; a reset keeps them');
    expect(File('${refs.path}/master.md').existsSync(), isTrue,
        reason: 'a user-edited prompt pack is not something Reset may destroy');
  });

  group('stores', () {
    test('SrsStore.clearAll empties the deck', () {
      final srs = SrsStore.open('${tmp.path}/srs.db');
      addTearDown(srs.close);
      srs.insertCard(
        expression: 'hello',
        reading: 'halou',
        glossesJson: '[]',
        contextSentence: 'say hello',
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      expect(srs.totalCount, 1);
      srs.clearAll();
      expect(srs.totalCount, 0,
          reason: 'a deck surviving a reset is a reset that looks broken');
    });

    test('MistakeStore.clear empties the bank', () async {
      final m = MistakeStore('${tmp.path}/mistakes.json');
      await m.load();
      await m.addOrBump(
          original: 'wich', corrected: 'which', explanations: 'context');
      expect(m.totalCount, 1);
      await m.clear();
      expect(m.totalCount, 0);
    });
  });
}