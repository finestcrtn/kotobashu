// Desktop spoken-language probabilities, using the SAME CPU-only native
// library the Android build uses (whisper_cpp_flutter_plus).
//
// This mirrors the Android LID exactly: one encoder pass fills probabilities
// for all languages, and the caller keeps only the two active pair languages.
// The library is loaded from KOTOBA_WHISPER_FFI_LIB, or from beside the app
// executable in packaged releases.
library;

import 'dart:typed_data';

import 'package:whisper_cpp_flutter_plus/whisper_cpp_flutter_plus.dart';

import '../debug/debug_log.dart';

class DesktopLanguageScorer {
  DesktopLanguageScorer._(this._engine);

  final WhisperEngine _engine;
  static DesktopLanguageScorer? _instance;

  static Future<DesktopLanguageScorer> open({required String model}) async {
    final cached = _instance;
    if (cached != null) return cached;
    // On packaged Linux builds the .so lives in usr/bin/lib (already on
    // LD_LIBRARY_PATH), so the plugin's bare-name lookup succeeds. In dev
    // builds it is found via KOTOBA_WHISPER_FFI_LIB.
    final engine = await WhisperEngine.load(model);
    _instance = DesktopLanguageScorer._(engine);
    DebugLog.log('STT-LID', 'desktop scorer loaded from $model');
    return _instance!;
  }

  Future<Map<String, double>> scores(Float32List pcm16k,
          {int threads = 4, int audioContext = 160}) =>
      _engine.languageProbs(pcm16k,
          threads: threads, audioContext: audioContext);

  void close() {
    _instance?._engine.dispose();
    _instance = null;
  }
}
