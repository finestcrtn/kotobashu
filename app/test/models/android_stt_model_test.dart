// On Android, onboarding and speech setup must provision ONLY the smaller
// base Whisper model. The 181 MB small model is desktop-only: shipping both
// would make a first launch download ~240 MB for no benefit on a phone.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/platform/app_platform.dart';

void main() {
  tearDown(() => AppPlatform.setAndroidForTests(null));

  test('Android provisions base-q5_1 and VAD, never small-q5_1', () {
    AppPlatform.setAndroidForTests(true);
    final artifacts = SttModelCatalog.all.map((a) => a.path).toList();
    expect(artifacts, contains('ggml-base-q5_1.bin'));
    expect(artifacts, contains('ggml-silero-v6.2.0.bin'));
    expect(artifacts, isNot(contains('ggml-small-q5_1.bin')));
    expect(SttModelCatalog.totalBytes,
        SttModelCatalog.whisperBase.sizeBytes + SttModelCatalog.sileroVad.sizeBytes);
  });

  test('desktop keeps the accurate small-q5_1 model', () {
    AppPlatform.setAndroidForTests(false);
    final artifacts = SttModelCatalog.all.map((a) => a.path).toList();
    expect(artifacts, contains('ggml-small-q5_1.bin'));
    expect(artifacts, isNot(contains('ggml-base-q5_1.bin')));
  });
}
