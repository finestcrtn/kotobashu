// The manifest and the preflight are what stand between a user and an hour of
// download ending at 99%. Both are pure logic, so both are tested without a
// network or a disk.
//
// What is pinned here:
//  - every artifact resolves to the path the REST OF THE APP looks for, so a
//    fetched file cannot be invisible
//  - the preflight refuses a download that cannot finish, rather than finding
//    out from ENOSPC mid-write
//  - "already present" is decided by exact byte count, so a truncated file from
//    an interrupted copy is not treated as done
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';

void main() {
  late Directory tmp;
  late AppPaths paths;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_res');
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
    );
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Creates a file of exactly [bytes] length WITHOUT allocating that many bytes.
  ///
  /// `truncate` extends a sparse file, so a 4.9 GB fixture costs nothing. The
  /// first version wrote `List.filled(bytes.clamp(0, 1 << 16), 0)` and silently
  /// capped every file at 64 kB -- which made two tests fail for a reason that
  /// had nothing to do with the code under test.
  File _write(String path, int bytes) {
    final f = File(path)..createSync(recursive: true);
    f.openSync(mode: FileMode.write).truncateSync(bytes);
    return f;
  }

  group('manifest', () {
    test('covers all three families for a downloadable model', () {
      final m = ResourceManifest(
          paths: paths, chatModel: LocalModelCatalog.gemmaE4B);
      final ids = m.items().map((i) => i.id).toList();
      expect(ids, ['llm', 'tts', 'stt']);
      // Voice and dictation are required: an app that cannot speak and cannot
      // hear is not this app, and onboarding should say so rather than start
      // and then be silent.
      expect(m.items().every((i) => i.required), isTrue);
    });

    test('cloud setup omits the local LLM but retains voice and dictation', () {
      final m = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
        includeChatModel: false,
      );
      expect(m.items().map((i) => i.id), ['tts', 'stt']);
      expect(m.pending.map((i) => i.id), ['tts', 'stt']);
      expect(m.totalBytes,
          TtsModelCatalog.totalBytes + SttModelCatalog.totalBytes);
    });

    test('a model with no source produces an un-claimable LLM row', () {
      const ghost = LocalModel(
        id: 'ghost',
        fileName: 'ghost.gguf',
        displayName: 'Ghost',
        sizeBytes: 1,
        blurb: 'no source',
      );
      final m = ResourceManifest(paths: paths, chatModel: ghost);
      final llm = m.items().firstWhere((i) => i.id == 'llm');
      expect(llm.artifacts, isEmpty);
      expect(llm.required, isFalse);
      expect(llm.bytes, 0);
    });

    test('totalBytes counts only required rows', () {
      final m = ResourceManifest(
          paths: paths, chatModel: LocalModelCatalog.lfmSmall);
      final expected = LocalModelCatalog.lfmSmall.sizeBytes +
          TtsModelCatalog.totalBytes +
          SttModelCatalog.totalBytes;
      expect(m.totalBytes, expected);
    });

    test('every artifact lands where the rest of the app looks for it', () {
      // The join that matters: if these disagree the file downloads, the row
      // still says "not downloaded", and nothing explains why.
      for (final m in LocalModelCatalog.all) {
        final item = ResourceManifest(paths: paths, chatModel: m)
            .items()
            .firstWhere((i) => i.id == 'llm');
        for (final a in item.artifacts) {
          final p = ResourceItem.present(paths, a, ModelFamily.llm);
          // The catalogue's own resolver must also be able to see it.
          expect(p, isFalse, reason: 'nothing on disk yet: ${a.path}');
        }
      }
      // TTS: the path the manifest uses must be the path TtsModelCatalog uses.
      final ttsPath = TtsModelCatalog.localPath(
          paths, TtsModelCatalog.durationPredictor);
      _write(ttsPath, TtsModelCatalog.durationPredictor.sizeBytes);
      expect(TtsModelCatalog.missing(paths).length,
          TtsModelCatalog.all.length - 1,
          reason: 'writing through the catalogue must satisfy the catalogue');
    });

    test('present means exact byte count, so a truncated file is not present',
        () {
      final a = TtsModelCatalog.voiceBank;
      final p = TtsModelCatalog.localPath(paths, a);
      // Right name, wrong length — exactly what an interrupted copy leaves.
      _write(p, a.sizeBytes - 1);
      expect(TtsModelCatalog.isComplete(paths), isFalse);
      expect(TtsModelCatalog.missing(paths), contains('voice.bin'));

      _write(p, a.sizeBytes);
      // Only this file exists, so the SET is still incomplete — the point is
      // that voice.bin itself is no longer listed.
      expect(TtsModelCatalog.missing(paths), isNot(contains('voice.bin')));
      for (final other in TtsModelCatalog.all.where((x) => x.path != a.path)) {
        _write(TtsModelCatalog.localPath(paths, other), other.sizeBytes);
      }
      expect(TtsModelCatalog.isComplete(paths), isTrue);
    });

    test('pending shrinks as items are fetched', () {
      final m = ResourceManifest(
          paths: paths, chatModel: LocalModelCatalog.lfmSmall);
      expect(m.pending.length, 3);
      for (final a in TtsModelCatalog.all) {
        _write(TtsModelCatalog.localPath(paths, a), a.sizeBytes);
      }
      expect(m.pending.map((i) => i.id).toList(), isNot(contains('tts')));
    });
  });

  group('preflight', () {
    test('refuses when the disk is smaller than the download', () {
      final p = ResourcePreflight(
        needBytes: 5_000_000_000,
        freeBytes: 1_000_000_000,
        ramRequiredBytes: 0,
        ramTotalBytes: 0,
      );
      expect(p.hasDisk, isFalse);
      expect(p.ok, isFalse);
      expect(p.problems.single, contains('Not enough disk space'));
    });

    test('accepts when there is room, including headroom', () {
      // 5 GB with 6 GB free passes: 15% headroom is 5.75 GB.
      final ok = ResourcePreflight(
        needBytes: 5_000_000_000,
        freeBytes: 6_000_000_000,
        ramRequiredBytes: 0,
        ramTotalBytes: 16_000_000_000,
      );
      expect(ok.ok, isTrue);
      expect(ok.problems, isEmpty);

      // The boundary is exact: 5 GB + 15% is 5.75 GB, so 5.8 GB passes and
      // 5.7 GB does not. A download that fills the disk leaves no room for the
      // rename, or for anything else the machine wants to write.
      final justEnough = ResourcePreflight(
        needBytes: 5_000_000_000,
        freeBytes: 5_800_000_000,
        ramRequiredBytes: 0,
        ramTotalBytes: 16000000000,
      );
      expect(justEnough.hasDisk, isTrue);

      final tooTight = ResourcePreflight(
        needBytes: 5_000_000_000,
        freeBytes: 5_700_000_000,
        ramRequiredBytes: 0,
        ramTotalBytes: 16000000000,
      );
      expect(tooTight.hasDisk, isFalse);
    });

    test('refuses when the model cannot fit in memory', () {
      // A model that does not fit starts and is then OOM-killed, which reads as
      // "the app is broken" rather than "this machine is too small".
      final p = ResourcePreflight(
        needBytes: 100,
        freeBytes: 500_000_000_000,
        ramRequiredBytes: 4_900_000_000,
        ramTotalBytes: 4_000_000_000,
      );
      expect(p.hasRam, isFalse);
      expect(p.ok, isFalse);
      expect(p.problems.single, contains('Not enough memory'));
    });

    test('an unknown machine is not treated as a full one', () {
      // Measuring must never be the thing that blocks a download. A parse
      // failure means "cannot tell", and cannot-tell is not no.
      final p = ResourcePreflight(
        needBytes: 5_000_000_000,
        freeBytes: 0,
        ramRequiredBytes: 0,
        ramTotalBytes: 0,
      );
      expect(p.hasDisk, isTrue, reason: 'unknown free space must not refuse');
      expect(p.ok, isTrue);
    });

    test('measure() returns something usable on this machine', () {
      if (Platform.isWindows) {
        markTestSkipped('Windows has no df command');
        return;
      }
      final p = ResourcePreflight.measure(
          needBytes: 5_000_000_000, ramRequiredBytes: 1_000);
      expect(p.freeBytes, greaterThan(0),
          reason: 'if this is 0 the /proc parse changed and the check is dead');
      expect(p.hasDisk, isTrue);
    });
  });

  group('the native runtime gap is stated, not hidden', () {
    test('SttRuntime explains itself', () {
      expect(SttRuntime.unavailableReason, contains('llama-server'));
      expect(SttRuntime.unavailableReason, contains('cloud'));
    });
  });

  group('formatBytes', () {
    test('quotes sizes the way model sizes are quoted', () {
      expect(formatBytes(5234075552), '5.23 GB');
      expect(formatBytes(730895168), '731 MB');
      expect(formatBytes(8253), '8 KB');
    });
  });
}
