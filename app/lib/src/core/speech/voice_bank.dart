import 'dart:io';
import 'dart:typed_data';

/// Reading the Supertonic voice bank so the UI can offer a real choice.
///
/// The bank is one file holding N voices, indexed by `sid` at synthesis time:
/// the app had always passed 0, so it only ever used voice 0. Layout (read from
/// sherpa-onnx's `ParseVoiceStyleFromBinary`, verified against the loader):
///
///   6 x int64 header: [num_speakers, ttl_n, ttl_dim, num_speakers, dp_n, dp_dim]
///   then N*ttl_n*ttl_dim float32 (all TTL, contiguous)
///   then N*dp_n*dp_dim  float32 (all DP, contiguous)
///
/// Only the count is needed here; the shapes are validated so a corrupt or
/// unexpected bank degrades to a single voice instead of sending the model a
/// `sid` it will silently clamp to 0 (sherpa-onnx logs a warning and falls back,
/// which would look like "the voice switch does nothing").
const int kVoiceBankHeaderBytes = 48;

/// Voice used until the user picks one.
const int kDefaultVoiceId = 0;

/// Fallback when the bank cannot be read. Matches the stock bank so a
/// corrupt/missing file still yields a working voice rather than nothing.
const int kFallbackVoiceCount = 1;

/// Number of voices in the bank at [path], or [kFallbackVoiceCount] if it is
/// missing, truncated, or does not carry the shapes this build understands.
int voiceCountFromBank(String path) {
  final file = File(path);
  if (!file.existsSync()) return kFallbackVoiceCount;
  Uint8List head;
  try {
    final raf = file.openSync();
    try {
      if (raf.lengthSync() < kVoiceBankHeaderBytes) return kFallbackVoiceCount;
      head = raf.readSync(kVoiceBankHeaderBytes);
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return kFallbackVoiceCount;
  }

  final bd = ByteData.sublistView(head);
  final dims = <int>[for (var i = 0; i < 6; i++) bd.getInt64(i * 8, Endian.little)];
  final n = dims[0];
  final ttlN = dims[1];
  final ttlDim = dims[2];
  final n2 = dims[3];
  final dpN = dims[4];
  final dpDim = dims[5];
  // The loader rejects non-positive dims and requires dims[0] == dims[3], so
  // anything else would be refused outright.
  if (dims.any((d) => d <= 0)) return kFallbackVoiceCount;
  if (n2 != n) return kFallbackVoiceCount;
  // The shapes this build was built against (50x256 TTL, 8x16 DP).
  if (ttlN * ttlDim != 12800 || dpN * dpDim != 128) {
    return kFallbackVoiceCount;
  }
  final expected = kVoiceBankHeaderBytes + (n * 12800 + n * 128) * 4;
  if (file.lengthSync() != expected) return kFallbackVoiceCount;
  return n;
}

/// Clamps a stored/requested voice id into a bank of [count] voices.
///
/// Out-of-range `sid` is not an error in sherpa-onnx — it logs and falls back to
/// voice 0 — so a stale id after the bank shrinks would look like a broken
/// switch. Clamping here keeps the UI honest.
int clampVoiceId(int id, int count) {
  if (count <= 0) return kDefaultVoiceId;
  if (id < 0) return 0;
  if (id >= count) return count - 1;
  return id;
}
