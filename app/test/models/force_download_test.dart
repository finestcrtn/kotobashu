// The developer switch that forces a re-download, and the default that does not.
//
// It exists because the download path has never actually run: this machine has
// every model, so every download was correctly skipped, and "correctly skipped"
// looks exactly like "broken" until something forces the bytes to move.
//
// The property that matters most is the one that is easy to get wrong: **forcing
// only the manifest is not enough.** The manifest would offer the download, and
// the downloader would then hash the existing file, find it correct, and return
// without transferring anything. A completed bar, instantly, proving nothing.
// Both call sites are covered below.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppPaths paths;
  late bool? savedOverride;
  late Map<String, int> virtualArtifacts;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_force');
    virtualArtifacts = {};
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
      adoptedModelDirs: ['${tmp.path}/adopted'],
      // The test only exercises manifest presence decisions. Pretend the
      // model files are present instead of allocating multi-gigabyte fixtures
      // under Temp on every test run.
      artifactPresenceCheck: (path, bytes) =>
          virtualArtifacts[p.normalize(path)] == bytes,
    );
    // `Platform.environment` is unmodifiable on this SDK, so the switch is
    // flipped through its documented seam rather than by mutating the
    // environment. Null = off, which is what the environment says here.
    savedOverride = DownloadMode.override;
    DownloadMode.override = false;
  });

  tearDown(() {
    DownloadMode.override = savedOverride;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void provisionEverything() {
    for (final a in TtsModelCatalog.all) {
      virtualArtifacts[p.normalize(TtsModelCatalog.localPath(paths, a))] =
          a.sizeBytes;
    }
    for (final a in SttModelCatalog.all) {
      virtualArtifacts[p.normalize(SttModelCatalog.localPath(paths, a))] =
          a.localSizeBytes;
    }
    virtualArtifacts[p.normalize(
          p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName),
        )] =
        LocalModelCatalog.gemmaE4B.sizeBytes;
  }

  group('the env var is the only switch', () {
    // **This inverts an earlier decision in this very file.** A marker file in
    // the data folder used to force a re-download, and it was removed because
    // a file on disk does not know how the next launch happens. A machine
    // tested once re-downloaded 5.57 GB forever after, and nothing on the
    // screen explained why. An environment variable is per-process by
    // definition, which is exactly the property that was wanted.
    //
    // So the rule these tests pin is: **only the environment decides.** Nothing
    // else, ever, and nothing survives a relaunch.

    test('a stray marker file in the data folder does NOT force anything', () {
      // The scenario that used to be a feature. It must now be a no-op.
      Directory('${tmp.path}/data').createSync(recursive: true);
      File('${tmp.path}/data/force-download').createSync();
      expect(
        DownloadMode.force,
        isFalse,
        reason: 'a file on disk must not override how this launch was made',
      );
    });

    test('the switch says how it was decided', () {
      expect(
        DownloadMode.describe(),
        startsWith('normal'),
        reason: 'describe() must not claim a marker that no longer exists',
      );
    });
  });

  test('off by default — the shipping behaviour', () {
    expect(
      DownloadMode.force,
      isFalse,
      reason: 'nothing may be forced unless explicitly asked for',
    );
    expect(DownloadMode.describe(), startsWith('normal'));
  });

  group('with the switch OFF', () {
    test('a provisioned machine has nothing to download', () {
      provisionEverything();
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      );
      expect(m.pending, isEmpty);
      expect(m.pendingBytes, 0);
    });

    test('the downloader trusts a verified file', () async {
      // Real bytes, so the hash matches and the early return is meaningful.
      const content = '{"a":1}';
      final a = ModelArtifact(
        repo: 'acme/weights',
        commit: '0000000000000000000000000000000000000000',
        path: 'probe.bin',
        sizeBytes: content.length,
        sha256: sha256OfBytes(content.codeUnits),
        licence: 'test',
      );
      File('${paths.ttsDir}/${a.path}')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      final dl = ModelDownloader(destinationDir: Directory(paths.ttsDir));
      expect(await dl.isVerified(a), isTrue);
      expect(dl.isPresentBySize(a), isTrue);
    });
  });

  group('with the switch ON', () {
    setUp(() => DownloadMode.override = true);

    test('it reports itself', () {
      expect(DownloadMode.force, isTrue);
      expect(DownloadMode.describe(), contains('FORCED'));
    });

    test('call site 1 — the manifest sees nothing as present', () {
      provisionEverything();
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      );
      expect(m.pending.map((i) => i.id).toList(), [
        'llm',
        'tts',
        'stt',
      ], reason: 'everything must look absent');
      expect(m.pendingBytes, greaterThan(5_000_000_000));
      // And it is the REAL size, not a guess: this is the number the button
      // will promise the user.
      expect(
        m.pendingBytes,
        LocalModelCatalog.gemmaE4B.sizeBytes +
            TtsModelCatalog.totalBytes +
            SttModelCatalog.totalBytes,
      );
    });

    test('call site 2 — the downloader refuses to trust a correct file', () async {
      // **The trap.** Without this, forcing only the manifest produces a bar that
      // completes instantly having moved zero bytes.
      const content = '{"a":1}';
      final a = ModelArtifact(
        repo: 'acme/weights',
        commit: '0000000000000000000000000000000000000000',
        path: 'probe.bin',
        sizeBytes: content.length,
        sha256: sha256OfBytes(content.codeUnits),
        licence: 'test',
      );
      final target = File('${paths.ttsDir}/${a.path}')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      // No-op sleep: this test is about *whether a transfer is attempted*, and
      // the real backoff (2s + 4s + 8s + 16s) would otherwise blow the 30s test
      // timeout while the point-less connection to a dead port is retried.
      final dl = ModelDownloader(
        destinationDir: Directory(paths.ttsDir),
        maxAttempts: 2,
        sleep: (_) async {},
      );

      expect(
        await dl.isVerified(a),
        isFalse,
        reason: 'the file IS correct; forcing must say it is not',
      );
      expect(dl.isPresentBySize(a), isFalse);

      // And the early return in `download` is skipped, so it really fetches.
      // Pointed at an unroutable host: if the early return is still in place
      // this SUCCEEDS (wrongly), and if it is gone this FAILS loudly — which is
      // what proves the bytes would move.
      await expectLater(
        dl.download(a.copyWithUrlOverride('http://127.0.0.1:1')),
        throwsA(isA<DownloadException>()),
        reason: 'a forced download must actually attempt a transfer',
      );
      expect(
        target.existsSync(),
        isTrue,
        reason: 'a failed forced download must not destroy the existing file',
      );
    });

    test('turning it off again restores the trusting behaviour', () {
      DownloadMode.override = false;
      expect(DownloadMode.force, isFalse);
      provisionEverything();
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
      );
      expect(
        m.pending,
        isEmpty,
        reason: 'reverting must be one unset, with no rebuild',
      );
    });
  });
}
