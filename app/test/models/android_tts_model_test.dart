import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/platform/app_platform.dart';
import 'package:kotoba/src/core/speech/speech_worker.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

void main() {
  tearDown(() => AppPlatform.setAndroidForTests(null));

  group('Android TTS model pack', () {
    test('uses the ARM-optimized four models only on Android', () {
      final android = TtsModelCatalog.androidAll;
      expect(android, hasLength(7));
      expect(
        TtsModelCatalog.modelsFor(android: false),
        same(TtsModelCatalog.all),
      );
      for (final a in android.take(4)) {
        expect(a.repo, 'AlexeyNe/supertonic-3-android-onnx');
        expect(a.commit, '49100f077ce142d69cbf72c8800881dbbc106001');
        expect(a.localName, endsWith('.int8.onnx'));
      }
      expect(
        android.map((a) => a.localName ?? p.basename(a.path)).toList(),
        TtsModelCatalog.all
            .map((a) => a.localName ?? p.basename(a.path))
            .toList(),
      );
    });

    test('reuses the three unchanged files instead of re-downloading them', () {
      expect(
        TtsModelCatalog.androidAll.skip(4),
        orderedEquals(TtsModelCatalog.all.skip(4)),
      );
    });

    test(
      'localPath resolves the worker filename, not the URL filename',
      () async {
        final dir = await Directory.systemTemp.createTemp('kotoba-tts-');
        addTearDown(() => dir.delete(recursive: true));
        final paths = AppPaths(
          dataRoot: p.join(dir.path, 'data'),
          modelsRoot: p.join(dir.path, 'models'),
          cacheRoot: p.join(dir.path, 'cache'),
        );
        final a = TtsModelCatalog.androidVectorEstimator;
        expect(
          p.basename(TtsModelCatalog.localPath(paths, a)),
          'vector_estimator.int8.onnx',
        );
        final renamed = ResourceItem(
          id: 'tts',
          family: ModelFamily.tts,
          label: 'Voice',
          why: 'test',
          artifacts: [a],
          bytes: a.sizeBytes,
        ).localArtifacts(paths).single;
        expect(renamed.localName, 'vector_estimator.int8.onnx');
      },
    );
  });

  group('platform-specific synthesis knobs', () {
    test('both platforms use 4 threads and 5 steps', () {
      AppPlatform.setAndroidForTests(true);
      expect(defaultTtsNumThreads, 4);
      expect(defaultTtsNumSteps, 5);
      AppPlatform.setAndroidForTests(false);
      expect(defaultTtsNumThreads, 4);
      expect(defaultTtsNumSteps, 5);
    });
  });
}
