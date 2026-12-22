// Only the single most recent unfinished drill run is remembered. Starting any
// other lesson overwrites this snapshot, and completing a lesson clears it.
library;

class DrillResumeState {
  const DrillResumeState({
    required this.resourceKey,
    required this.seed,
    required this.enabledKinds,
    required this.index,
    this.retryPhase = false,
    this.failedOriginalIndices = const [],
    this.correctCount = 0,
    this.retryFixed = 0,
  });

  /// Identifies the exact resource + lesson variant being played.
  final String resourceKey;
  final int seed;
  final List<String> enabledKinds;
  final int index;
  final bool retryPhase;
  final List<int> failedOriginalIndices;
  final int correctCount;
  final int retryFixed;

  Map<String, dynamic> toJson() => {
    'resourceKey': resourceKey,
    'seed': seed,
    'enabledKinds': enabledKinds,
    'index': index,
    'retryPhase': retryPhase,
    'failedOriginalIndices': failedOriginalIndices,
    'correctCount': correctCount,
    'retryFixed': retryFixed,
  };

  static DrillResumeState? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['resourceKey']?.toString() ?? '';
    if (key.isEmpty) return null;
    final kinds = raw['enabledKinds'];
    final seed = raw['seed'];
    final index = raw['index'];
    if (kinds is! List || seed is! int || index is! int || index < 0) {
      return null;
    }
    final failed = raw['failedOriginalIndices'];
    return DrillResumeState(
      resourceKey: key,
      seed: seed,
      enabledKinds: [for (final k in kinds) k.toString()],
      index: index,
      retryPhase: raw['retryPhase'] == true,
      failedOriginalIndices: failed is List
          ? [
              for (final f in failed)
                if (f is int && f >= 0) f,
            ]
          : const [],
      correctCount: raw['correctCount'] is int ? raw['correctCount'] as int : 0,
      retryFixed: raw['retryFixed'] is int ? raw['retryFixed'] as int : 0,
    );
  }
}
