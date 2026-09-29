/// The ten voices in the Supertonic bank, named.
///
/// The bank is an anonymous set of style vectors — `voice.bin` carries a count
/// and the maths, nothing else. There is no notion of a name, a gender or a
/// personality on disk, so the `sid` → character mapping lives here. Ids are
/// positions in the bank and must not be reordered: each one was identified by
/// ear from a rendered sample (`tool/voice_probe.dart`), which is the only way to
/// tell an unlabeled voice apart from another.
library;

/// One selectable voice.
class VoiceInfo {
  const VoiceInfo({
    required this.id,
    required this.name,
    required this.gender,
    required this.tagline,
    required this.description,
  });

  /// Index into the bank — what `sid` is given.
  final int id;
  final String name;
  final String gender;

  /// The short "what is it like" line, e.g. "soft and friendly".
  final String tagline;

  /// The longer description shown under the name.
  final String description;

  @override
  String toString() => 'VoiceInfo($id, $name)';
}

/// Every voice, in bank order. Index in this list == [VoiceInfo.id].
const List<VoiceInfo> kVoices = [
  VoiceInfo(
    id: 0,
    name: 'Nao',
    gender: 'Female',
    tagline: 'soft and friendly',
    description:
        'She sounds like a gentle café greeter who is always easy to talk to.',
  ),
  VoiceInfo(
    id: 1,
    name: 'Momo',
    gender: 'Female',
    tagline: 'bright and high-energy',
    description: 'She is peppy, bubbly, and a bit annoying in a cute way.',
  ),
  VoiceInfo(
    id: 2,
    name: 'Shizuka',
    gender: 'Female',
    tagline: 'calm and quiet',
    description:
        'She sounds like a late-night radio host who never raises her voice.',
  ),
  VoiceInfo(
    id: 3,
    name: 'Hina',
    gender: 'Female',
    tagline: 'loud and hyper',
    description: 'She is bright, teasing, and cheerfully chaotic.',
  ),
  VoiceInfo(
    id: 4,
    name: 'Yuzu',
    gender: 'Female',
    tagline: 'soft and soothing',
    description:
        'She is the Mommy voice, warm and reassuring like a cozy blanket.',
  ),
  VoiceInfo(
    id: 5,
    name: 'Tora',
    gender: 'Male',
    tagline: 'energetic and deep',
    description:
        'He sounds like a friendly big-bro gym buddy who hypes you up.',
  ),
  VoiceInfo(
    id: 6,
    name: 'Rei',
    gender: 'Male',
    tagline: 'deep and even-toned',
    description:
        'He sounds cool, flat, and emotionless, like a noir detective reading '
        'a tax form.',
  ),
  VoiceInfo(
    id: 7,
    name: 'Haru',
    gender: 'Male',
    tagline: 'warm and steady',
    description:
        'He is caring and patient, like an older brother who always listens.',
  ),
  VoiceInfo(
    id: 8,
    name: 'Hikaru',
    gender: 'Male',
    tagline: 'light and gentle',
    description:
        'He is soft-spoken, polite, and slightly ethereal, like a kind anime '
        'healer.',
  ),
  VoiceInfo(
    id: 9,
    name: 'Hiro',
    gender: 'Male',
    tagline: 'steady and dependable',
    description:
        'He is the Daddy voice, calm and warm with proud dad energy.',
  ),
];

/// The order voices are **shown** in, as bank ids.
///
/// Purely presentational. [kVoices] stays in bank order (its index IS the `sid`,
/// and a test pins that), so reordering it would renumber the voices and point
/// a saved selection at a different voice. This list is the only place display
/// order lives, and it is just a permutation of every id.
///
/// The first three are the ones asked for up front; everything after them keeps
/// bank order. The list is validated against [kVoices] by a test, so dropping or
/// duplicating an id here is a failing test rather than a voice that silently
/// disappears from the picker.
const List<int> kVoiceDisplayOrder = [
  2, // Shizuka
  4, // Yuzu
  9, // Hiro
  0, // Nao
  1, // Momo
  3, // Hina
  5, // Tora
  6, // Rei
  7, // Haru
  8, // Hikaru
];

/// The voices to render in the picker, in [kVoiceDisplayOrder] and limited to
/// the voices [count] the loaded bank can actually produce.
List<VoiceInfo> voicesForDisplay(int? count) {
  final out = <VoiceInfo>[];
  for (final id in kVoiceDisplayOrder) {
    if (count != null && id >= count) continue;
    final v = voiceById(id);
    if (v != null) out.add(v);
  }
  return out;
}

/// Slowest the speech slider goes. Below this the model starts dropping words.
const double kMinSpeechSpeed = 0.5;

/// Fastest the speech slider goes.
///
/// 1.0 is already the model's own natural rate and the top of its comfortable
/// range — measured by ear as "super fast" — so the slider stops there rather
/// than pushing into territory where the model starts swallowing syllables.
const double kMaxSpeechSpeed = 1.0;

/// The rate a fresh install speaks at: a touch under natural, which is where
/// Japanese is easiest to follow for a learner. Also what the reset returns to.
const double kDefaultSpeechSpeed = 0.9;

/// Whether a fresh install adds breath/laugh/cough sounds to replies.
///
/// On by default, because it is the feature, but it is one tap from off in the
/// voice menu: the sounds are an embellishment, and a learner who is following
/// the grammar of the sentence should be able to switch them off without
/// touching config.json.
const bool kDefaultExpressionTags = true;

/// Keeps a stored or dragged speed inside the slider's range.
///
/// Out of range would otherwise reach the model, which rejects `speed <= 0`
/// outright and treats anything wildly high as unintelligible.
double clampSpeechSpeed(double v) {
  if (v.isNaN) return kDefaultSpeechSpeed;
  if (v < kMinSpeechSpeed) return kMinSpeechSpeed;
  if (v > kMaxSpeechSpeed) return kMaxSpeechSpeed;
  return v;
}

/// The catalog entry for [id], or null when the bank is smaller than the
/// catalog (a truncated/odd bank) — the caller then falls back to a safe
/// default rather than showing a name for a voice that cannot be produced.
VoiceInfo? voiceById(int id) {
  for (final v in kVoices) {
    if (v.id == id) return v;
  }
  return null;
}
