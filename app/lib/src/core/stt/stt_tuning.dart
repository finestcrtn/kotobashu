// Shared STT tuning knobs for every platform.
//
// Rebuild with e.g.
//   flutter build <target> --release \
//     --dart-define=KOTOBA_STT_BEAM=5 --dart-define=KOTOBA_STT_TEMP=0.1
// to try a different accuracy/speed balance without touching source.
// Temp is expressed in hundredths because Dart has no double.fromEnvironment.
library;

const int kSttBeamSize = int.fromEnvironment('KOTOBA_STT_BEAM', defaultValue: 3);
const double kSttTemperature =
    int.fromEnvironment('KOTOBA_STT_TEMP', defaultValue: 0) / 100.0;
const int kSttThreads = int.fromEnvironment('KOTOBA_STT_THREADS', defaultValue: 4);

/// whisper.cpp pads to a 1500-frame (30 s) audio context unless told
/// otherwise. Mel frames are 100 per second, so a short clip only needs its
/// own frames plus a little slack. Keeping the context short is the single
/// biggest STT speed win on both the native and subprocess engines.
int sttAudioContext(int samples16k) {
  final frames = (samples16k / 160).ceil() + 16;
  final rounded = (frames / 32).ceil() * 32;
  // whisper.cpp models have 1500 audio-context positions (30 s). Asking for
  // more would allocate oversized tensors or fail outright on long clips.
  return rounded.clamp(160, 1500);
}
