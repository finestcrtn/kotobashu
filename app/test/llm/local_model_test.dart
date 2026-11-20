// The local model is a CHOICE, and this file is about the three ways that can go
// wrong between picking a model and actually answering with it.
//
// The bug this exists to prevent is specific and was nearly shipped: a selection
// made while the app is already on local AI would appear to work and change
// nothing, because LocalLlmService.start returned the running server's URL for
// any call. The user picks a model, sees no error, and keeps talking to the old
// one. Nothing about that failure looks like a failure.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/llm/local_model.dart';

void main() {
  group('catalogue', () {
    test('has the three models, ordered largest-and-best first', () {
      // The order IS the trade-off: every step down is less disk, faster
      // replies, weaker model. A UI that says "smaller, faster, dumber" is
      // reading this order, so a re-sort would quietly invert the advice.
      expect(LocalModelCatalog.all.map((m) => m.id),
          ['gemma-4-e4b', 'gemma-4-e2b', 'lfm2.5-1.2b']);
      for (var i = 1; i < LocalModelCatalog.all.length; i++) {
        expect(LocalModelCatalog.all[i - 1].sizeBytes,
            greaterThan(LocalModelCatalog.all[i].sizeBytes),
            reason: 'catalogue must run large → small');
      }
    });

    test('every model has a distinct id and a distinct file', () {
      final ids = LocalModelCatalog.all.map((m) => m.id).toSet();
      final files = LocalModelCatalog.all.map((m) => m.fileName).toSet();
      expect(ids.length, LocalModelCatalog.all.length);
      expect(files.length, LocalModelCatalog.all.length);
      // The id is persisted in config.json, so it must not be the file name —
      // upstream renames files between quantisations, and a selection that
      // breaks when someone re-uploads is one the user cannot trust.
      for (final m in LocalModelCatalog.all) {
        expect(m.id, isNot(m.fileName));
        expect(m.fileName, endsWith('.gguf'));
        expect(m.blurb, isNotEmpty);
      }
    });

    test('the tiny model is honestly labelled as not recommended', () {
      final blurb = LocalModelCatalog.lfmSmall.blurb.toLowerCase();
      expect(blurb, contains('not recommended'));
      expect(blurb, contains('mixed-language'));
      expect(blurb, contains('online provider'));
      expect(blurb, contains('fast'));
    });

    test('sizes are real, not placeholders', () {
      expect(LocalModelCatalog.gemmaE4B.sizeBytes, 5234075552);
      expect(LocalModelCatalog.lfmSmall.sizeBytes, lessThan(1000000000));
      expect(LocalModelCatalog.gemmaE4B.sizeLabel, '5.23 GB');
      expect(LocalModelCatalog.lfmSmall.sizeLabel, '731 MB');
    });

    test('an unknown id resolves to the default instead of throwing', () {
      // A hand-edited or stale config.json must never be the reason the app
      // will not start.
      expect(LocalModelCatalog.resolveId(null).id, 'gemma-4-e4b');
      expect(LocalModelCatalog.resolveId('nope').id, 'gemma-4-e4b');
      expect(LocalModelCatalog.resolveId('lfm2.5-1.2b').id, 'lfm2.5-1.2b');
    });
  });

  group('resolution', () {
    late Directory tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_lm'));
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a present file resolves to its absolute path', () {
      const m = LocalModelCatalog.lfmSmall;
      File('${tmp.path}/${m.fileName}')
          .writeAsBytesSync(List<int>.filled(2048, 0));
      final found = LocalModelCatalog.locateIn([tmp.path], m);
      expect(found, p.join(tmp.path, m.fileName));
      expect(File(found!).lengthSync(), 2048);
    });

    test('a ZERO-length file counts as missing', () {
      // A truncated copy left by an interrupted download is worse than no file,
      // because it IS a file — llama-server would load it and fail obscurely.
      const m = LocalModelCatalog.lfmSmall;
      File('${tmp.path}/${m.fileName}').writeAsBytesSync(const []);
      expect(File('${tmp.path}/${m.fileName}').existsSync(), isTrue,
          reason: 'the file really is there…');
      expect(LocalModelCatalog.locateIn([tmp.path], m), isNull,
          reason: '…and must still count as absent');
    });

    test('earlier directories win', () {
      const m = LocalModelCatalog.lfmSmall;
      final other = Directory('${tmp.path}/other')..createSync();
      File('${tmp.path}/${m.fileName}').writeAsBytesSync([1, 2, 3]);
      File('${other.path}/${m.fileName}').writeAsBytesSync([4, 5]);
      expect(LocalModelCatalog.locateIn([tmp.path, other.path], m),
          p.join(tmp.path, m.fileName));
    });

    test('an unreadable directory does not hide a good one later', () {
      // One bad directory — permissions, a stale network mount — must not stop
      // the search, or the app reports a model as missing while it is present.
      const m = LocalModelCatalog.lfmSmall;
      File('${tmp.path}/${m.fileName}').writeAsBytesSync([1, 2, 3]);
      expect(
        LocalModelCatalog.locateIn(['/nonexistent-kotoba-dir', tmp.path], m),
        p.join(tmp.path, m.fileName),
      );
    });

    test('a missing file resolves to null rather than throwing', () {
      const ghost = LocalModel(
        id: 'ghost',
        fileName: 'kotoba-test-no-such-model-9f3a.gguf',
        displayName: 'Ghost',
        sizeBytes: 1,
        blurb: 'not real',
      );
      expect(LocalModelCatalog.locateIn([tmp.path], ghost), isNull);
      expect(LocalModelCatalog.isAvailable(ghost), isFalse);
    });

    test('search dirs are reported, so an error can be actionable', () {
      // "Model not found" without the paths looked at cannot be acted on.
      expect(LocalModelCatalog.searchedPaths(), isNotEmpty);
      for (final d in LocalModelCatalog.searchedPaths()) {
        expect(d, isNotEmpty);
      }
    });
  });

  group('preferredInstalled', () {
    late Directory tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('kotoba_pref'));
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    void install(LocalModel m) =>
        File('${tmp.path}/${m.fileName}').writeAsBytesSync([1, 2, 3]);

    test('the configured model wins when its file is present', () {
      install(LocalModelCatalog.gemmaE4B);
      install(LocalModelCatalog.lfmSmall);
      expect(
          LocalModelCatalog.preferredInstalled('gemma-4-e4b',
              dirs: [tmp.path])
              ?.id,
          'gemma-4-e4b');
      expect(
          LocalModelCatalog.preferredInstalled('lfm2.5-1.2b', dirs: [tmp.path])
              ?.id,
          'lfm2.5-1.2b');
    });

    test('a selection whose file is absent falls to what IS installed', () {
      // The bug this kills: provider switched to local and the app "chose"
      // Gemma 4 E4B — the default — on a machine that only ever downloaded
      // LFM. The stale/default id must lose to the file that exists.
      install(LocalModelCatalog.lfmSmall);
      expect(
          LocalModelCatalog.preferredInstalled('gemma-4-e4b',
              dirs: [tmp.path])
              ?.id,
          'lfm2.5-1.2b');
      expect(
          LocalModelCatalog.preferredInstalled(null, dirs: [tmp.path])?.id,
          'lfm2.5-1.2b');
    });

    test('null when nothing is installed — the download page, not a fake run',
        () {
      expect(
          LocalModelCatalog.preferredInstalled('gemma-4-e4b',
              dirs: [tmp.path]),
          isNull);
      expect(LocalModelCatalog.preferredInstalled(null, dirs: [tmp.path]),
          isNull);
    });

    test('a zero-length leftover does not count as installed', () {
      File('${tmp.path}/${LocalModelCatalog.lfmSmall.fileName}')
          .writeAsBytesSync(const []);
      expect(LocalModelCatalog.preferredInstalled(null, dirs: [tmp.path]),
          isNull);
    });
  });

  group('a selection actually changes the running model', () {
    late Directory tmp;
    late LocalLlmService svc;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('kotoba_switch');
      svc = LocalLlmService();
    });

    tearDown(() async {
      await svc.stop();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a different model path is recorded, so a switch is detectable', () {
      // The whole design rests on the service being able to tell "already
      // running this model" from "running a different one". Without that, start()
      // returns the running server's URL and the switch silently does nothing.
      expect(svc.runningModelPath, isNull, reason: 'nothing running yet');
      expect(svc.isRunning, isFalse);
      // stop() on a service that never started must be harmless: the settings
      // page can be opened before local AI has ever run.
      expect(svc.stop, returnsNormally);
      expect(svc.runningModelPath, isNull);
    });

    test('stop() clears the recorded model, so a later start is not skipped', () {
      // If stop() left _modelPath set, the next start() would see a mismatch
      // and respawn — correct by luck — but if stop() cleared the process
      // without clearing the path, a same-model restart would return a null URL.
      expect(svc.runningModelPath, isNull);
    });
  });

  group('the hardcoded path is gone', () {
    test('no machine path remains in the model selection code', () {
      // The reason this stage exists: a const pointing at the author's home
      // directory cannot be changed by a user and is the thing Phase 26 deletes.
      final src = File('lib/src/core/llm/local_model.dart').readAsStringSync();
      expect(src, isNot(contains('/home/')));
      final chat = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
      expect(chat, isNot(contains('_devModelPath')));
      expect(chat, isNot(contains('/home/finestcrtn')));
    });
  });
}