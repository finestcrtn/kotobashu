// Every platform provisions the same pinned base Whisper model (57 MB) plus
// Silero VAD. The old 181 MB small model was removed entirely: the dynamic
// audio context and pair-aware LID make base both fast and accurate.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';

void main() {
  test('onboarding provisions base-q5_1 and VAD on every platform', () {
    final artifacts = SttModelCatalog.all.map((a) => a.path).toList();
    expect(artifacts, contains('ggml-base-q5_1.bin'));
    expect(artifacts, contains('ggml-silero-v6.2.0.bin'));
    expect(artifacts, isNot(contains('ggml-small-q5_1.bin')));
    expect(SttModelCatalog.totalBytes,
        SttModelCatalog.whisperBase.sizeBytes + SttModelCatalog.sileroVad.sizeBytes);
  });

  test('base model is pinned and verified', () {
    expect(SttModelCatalog.whisperBase.sizeBytes, 59707625);
    expect(SttModelCatalog.whisperBase.sha256,
        '422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898');
  });
}
