/// Result types for the STT pipeline.
library;

enum SttPass { auto, forced, adjudicated }

class SttCandidate {
  final String text;
  final String lang;
  final double score;
  const SttCandidate({required this.text, required this.lang, required this.score});
}

class SttResult {
  final String text;
  final String lang;
  final double confidence;
  final SttPass pass;
  final List<SttCandidate> alternates;
  final bool needsAdjudication;
  final Duration elapsed;

  const SttResult({
    required this.text,
    required this.lang,
    required this.confidence,
    required this.pass,
    this.alternates = const [],
    this.needsAdjudication = false,
    required this.elapsed,
  });

  static const empty = SttResult(
    text: '',
    lang: 'und',
    confidence: 0,
    pass: SttPass.auto,
    elapsed: Duration.zero,
  );
}

/// Raw output from an SttEngine before policy/post-processing.
class RawTranscript {
  final String text;
  final String lang;
  final List<String> tokens;
  const RawTranscript({required this.text, this.lang = 'und', this.tokens = const []});
}
