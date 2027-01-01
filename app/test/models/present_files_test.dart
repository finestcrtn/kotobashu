// "If the file is present, use it. Do not download it again."
//
// This is the rule the user stated, and it is the rule that has to hold across
// onboarding, settings and the downloader itself — because a machine that has
// been developed on for months has every model already, and re-fetching 5 GB
// because someone opened a settings screen is the kind of thing that makes a
// working setup feel broken.
//
// The three layers it is proven at:
//   1. the manifest excludes present files from `pending`
//   2. the fetch loop skips a present artifact even inside a pending item
//   3. the downloader itself returns early for a complete, hash-verified file
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppPaths paths;
  late Map<String, int> virtualArtifacts;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_present');
    virtualArtifacts = {};
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
      artifactPresenceCheck: (path, bytes) =>
          virtualArtifacts[p.normalize(path)] == bytes,
    );
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void provisionFile(String path, int bytes) {
    virtualArtifacts[p.normalize(path)] = bytes;
  }

  void provision({bool includeLlm = true, bool includeStt = true}) {
    for (final a in TtsModelCatalog.all) {
      provisionFile(TtsModelCatalog.localPath(paths, a), a.sizeBytes);
    }
    if (includeStt) {
      for (final a in SttModelCatalog.all) {
        provisionFile(SttModelCatalog.localPath(paths, a), a.localSizeBytes);
      }
    }
    if (includeLlm) {
      provisionFile(
        p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName),
        LocalModelCatalog.gemmaE4B.sizeBytes,
      );
    }
  }

  group('manifest', () {
    test('nothing pending once everything is on disk', () {
      provision();
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      );
      expect(
        m.pending,
        isEmpty,
        reason: 'a provisioned machine must have nothing left to fetch',
      );
      expect(
        m.pendingBytes,
        0,
        reason: 'nothing may be claimed that will not move',
      );
      // `totalBytes` is a HARDWARE figure and stays non-zero on purpose -- it is
      // what the machine has to hold. Conflating it with pendingBytes is exactly
      // how a button offers to download 5 GB on a machine that already has it.
      expect(m.totalBytes, greaterThan(0));
    });

    test(
      'a missing family is still pending even when the rest are present',
      () {
        provision(includeStt: false);
        final m = ResourceManifest(
          paths: paths,
          chatModel: LocalModelCatalog.gemmaE4B,
        );
        expect(m.pending.map((i) => i.id).toList(), [
          'stt',
        ], reason: 'one missing family must not be masked by the others');
      },
    );

    test('a model that is NOT on disk is pending even when another is', () {
      provision(); // provisions gemma-4-e4b only
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.qwenSmall,
      );
      expect(m.pending.map((i) => i.id).toList(), [
        'llm',
      ], reason: 'each model is tracked on its own file, not on "some model"');
    });
  });

  group('remaining: what still has to be fetched', () {
    test('a fully-present item has nothing remaining', () {
      provision();
      for (final item in ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      ).items()) {
        expect(
          item.remaining(paths),
          isEmpty,
          reason: '${item.id} is on disk and must not be re-fetched',
        );
      }
    });

    test('a partly-present item returns only what is absent', () {
      // The item is pending because ONE of its files is missing. The other must
      // not be re-fetched, which is the case a naive `for (a in artifacts)`
      // gets wrong and a user notices as a 190 MB re-download.
      for (final a in TtsModelCatalog.all) {
        if (a.path != TtsModelCatalog.voiceBank.path) {
          provisionFile(TtsModelCatalog.localPath(paths, a), a.sizeBytes);
        }
      }
      final item = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      ).items().firstWhere((i) => i.id == 'tts');
      expect(item.isPresent(paths), isFalse);
      expect(item.missing(paths).map((a) => a.path), [
        TtsModelCatalog.voiceBank.path,
      ]);
      // `remaining` is what the fetch loop iterates, and it must return exactly
      // the one absent file. Deleting the `present` check from it fails here.
      expect(item.remaining(paths).map((a) => a.path), [
        TtsModelCatalog.voiceBank.path,
      ]);
      expect(item.localArtifacts(paths).length, TtsModelCatalog.all.length);
    });
  });

  group('an adopted file counts as present', () {
    // The third instance of the same bug, and the one that would have cost the
    // user 5.23 GB. The manifest used to check ONLY the download directory while
    // the catalogue checked that directory plus the conventional one — so the
    // catalogue said "present" and the manifest said "absent", and onboarding
    // re-downloaded a model that was sitting on the disk.
    test('a model in the conventional folder is NOT re-downloaded', () {
      // A catalog whose adopted directory is a temp dir we control.
      final adopted = Directory(p.join(tmp.path, 'adopted'));
      provisionFile(
        p.join(adopted.path, LocalModelCatalog.gemmaE4B.fileName),
        LocalModelCatalog.gemmaE4B.sizeBytes,
      );

      // Pretend that is the only place it could be found, by putting it in the
      // injected list rather than relying on the developer's real `$HOME`.
      final pathsWithAdoption = AppPaths(
        dataRoot: paths.dataRoot,
        modelsRoot: paths.modelsRoot,
        cacheRoot: paths.cacheRoot,
        adoptedModelDirs: [adopted.path],
        artifactPresenceCheck: (path, bytes) =>
            virtualArtifacts[p.normalize(path)] == bytes,
      );
      pathsWithAdoption.registerModelLocations();

      final dirs = ResourceItem.searchDirs(pathsWithAdoption, ModelFamily.llm);
      expect(
        dirs,
        contains(adopted.path),
        reason: 'the adopted directory must be searched at all',
      );
      // And it is searched BEFORE any download would be considered.
      final downloadDir = '${paths.llmDir}/gguf';
      expect(
        dirs.indexOf(adopted.path),
        greaterThan(dirs.indexOf(downloadDir)),
        reason:
            'adoption comes after the app\'s own directory — a file it '
            'fetched beats one it merely found',
      );

      final a = LocalModelCatalog.gemmaE4B.artifact!;
      expect(
        ResourceItem.locate(pathsWithAdoption, a, ModelFamily.llm),
        p.join(adopted.path, LocalModelCatalog.gemmaE4B.fileName),
        reason: 'the file is present, wherever it lives',
      );
    });

    test('the download directory is searched first', () {
      final dirs = ResourceItem.searchDirs(paths, ModelFamily.llm);
      expect(
        dirs.first,
        '${paths.llmDir}/gguf',
        reason: 'a file the app fetched beats one it merely found',
      );
    });
  });

  group('the downloader', () {
    // A purpose-built artifact whose content is reproducible here, so the hash
    // can be computed rather than hardcoded. Using a real 8253-byte catalog file
    // would mean writing 8253 bytes of exact JSON, and a test that depends on
    // that is a test that fails for reasons unrelated to the code.
    const content = '{"voice": true}';
    final artifact = ModelArtifact(
      repo: 'acme/weights',
      commit: '0000000000000000000000000000000000000000',
      path: 'probe.bin',
      sizeBytes: content.length,
      sha256: sha256OfBytes(content.codeUnits),
      licence: 'test',
    );

    test('a complete, hash-verified file is not downloaded again', () async {
      File(p.join(paths.ttsDir, artifact.path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      final dl = ModelDownloader(destinationDir: Directory(paths.ttsDir));

      expect(
        await dl.isVerified(artifact),
        isTrue,
        reason: 'real content, right hash — this one needs no fetching',
      );
      // And `download` hands back the existing path rather than starting a
      // transfer. Pointed at an unroutable host so any actual request fails:
      // if this ever hits the network the test fails instead of quietly
      // re-downloading 5 GB on a machine that already has it.
      final resultPath = await dl.download(
        artifact.copyWithUrlOverride('http://127.0.0.1:1'),
      );
      expect(resultPath, p.join(paths.ttsDir, artifact.path));
    });

    test('a file of the right size but wrong content is NOT trusted', () async {
      // Size alone is what the manifest uses, deliberately: hashing 4.87 GB on
      // every launch is minutes of I/O. This documents the boundary — the
      // downloader's own guard is the hash, and it must not be weakened to match
      // the cheap check.
      File(p.join(paths.ttsDir, artifact.path))
        ..createSync(recursive: true)
        ..writeAsStringSync('x' * content.length);

      final dl = ModelDownloader(destinationDir: Directory(paths.ttsDir));
      expect(
        dl.isPresentBySize(artifact),
        isTrue,
        reason: 'the cheap check cannot tell, and does not pretend to',
      );
      expect(
        await dl.isVerified(artifact),
        isFalse,
        reason: 'a same-length file with the wrong bytes must be re-fetched',
      );
    });
  });
}
