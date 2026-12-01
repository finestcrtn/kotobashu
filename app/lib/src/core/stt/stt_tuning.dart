// Shared STT tuning knobs for every platform.
//
// Rebuild with e.g.
//   flutter build <target> --release \
//     --dart-define=KOTOBA_STT_BEAM=5 --dart-define=KOTOBA_STT_TEMP=0.1
// to try a different accuracy/speed balance without touching source.
// Temp is expressed in hundredths because Dart has no double.fromEnvironment.
library;

const int kSttBeamSize = int.fromEnvironment('KOTOBA_STT_BEAM', defaultValue: 7);
// Keep this at 0. The grid showed that ANY temperature > 0 (even 0.01)
// reintroduces repetition loops and turns Japanese 散歩 into 3本. Beam search
// at temperature 0 is the only stable combination.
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
  // Measured on 22 local-TTS clips (single + mixed, 17 languages): below
  // 650 frames whisper.cpp either loops a decoded phrase forever (Hindi,
  // Spanish, German) or silently drops the tail of the utterance (Hindi at
  // 550-625). 650 is the smallest context that keeps the full transcript;
  // 1500 is the model's max (30 s). See tool/stt_eval_gen.dart and
  // tool/stt_eval_sweep.dart for the reproducible grid.
  return rounded.clamp(650, 1500);
}
