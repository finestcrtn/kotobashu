// CustomDrill content resource — one clean, expandable JSON sheet that powers
// every drill type.
//
// Everything in the lesson is derived from this one resource:
//   words      → match pairs, multiple choice, cloze distractors, lookup later
//   sentences  → word order, cloze, sentence multiple choice, story later
// Extra fields can be added over time without breaking older resources; the
// parser ignores unknown keys and supplies sensible defaults.
library;

import '../../core/stt/language_pair.dart';

enum DrillLevel {
  beginner(
    'beginner',
    'Beginner',
    wordCount: 5,
    sentenceCount: 3,
    dialogueLines: 3,
    storyLines: 3,
  ),
  normal(
    'normal',
    'Normal',
    wordCount: 6,
    sentenceCount: 4,
    dialogueLines: 4,
    storyLines: 3,
  ),
  intermediate(
    'intermediate',
    'Intermediate',
    wordCount: 7,
    sentenceCount: 5,
    dialogueLines: 6,
    storyLines: 4,
  ),
  advanced(
    'advanced',
    'Advanced',
    wordCount: 8,
    sentenceCount: 6,
    dialogueLines: 6,
    storyLines: 5,
  );

  const DrillLevel(
    this.id,
    this.label, {
    required this.wordCount,
    required this.sentenceCount,
    required this.dialogueLines,
    required this.storyLines,
  });

  final String id;
  final String label;

  /// Default number of lesson words for this level.
  final int wordCount;

  /// Default number of practice sentences for this level.
  final int sentenceCount;
  final int dialogueLines;
  final int storyLines;

  /// Parses a stored level id/label. [legacy] maps the pre-level-rename
  /// values (old easy -> Normal, old normal -> Intermediate).
  static DrillLevel fromId(Object? raw, {bool legacy = false}) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    if (value.isEmpty) return DrillLevel.normal;
    if (legacy) {
      if (value == 'easy' || value == 'easy level') return DrillLevel.normal;
      if (value == 'normal' || value == 'normal level') {
        return DrillLevel.intermediate;
      }
      if (value == 'rapid') return DrillLevel.normal;
    }
    for (final level in values) {
      if (level.id == value || level.label.toLowerCase() == value) return level;
    }
    if (value == 'easy') return DrillLevel.normal;
    return DrillLevel.normal;
  }
}

/// Whether a lesson practises vocabulary/topics or a specific grammar point.
/// Older cached lessons without a `mode` field default to vocabulary.
enum DrillMode {
  vocabulary('vocabulary'),
  grammar('grammar');

  const DrillMode(this.id);
  final String id;

  static DrillMode fromId(Object? raw) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    for (final mode in values) {
      if (mode.id == value) return mode;
    }
    return DrillMode.vocabulary;
  }
}

/// The structured first page of a grammar lesson: a short explanation,
/// key patterns, and example sentences. Kept separate from the practice
/// sentences so the intro teaches before the drills begin.
class DrillGrammarIntro {
  const DrillGrammarIntro({
    required this.overview,
    this.rules = const [],
    this.examples = const [],
  });

  final String overview;
  final List<String> rules;
  final List<DrillSentence> examples;

  bool get isEmpty =>
      overview.isEmpty && rules.isEmpty && examples.isEmpty;

  Map<String, dynamic> toJson() => {
    'overview': overview,
    if (rules.isNotEmpty) 'rules': rules,
    if (examples.isNotEmpty)
      'examples': [for (final e in examples) e.toJson()],
  };

  static DrillGrammarIntro? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final overview = _clean(raw['overview']?.toString());
    final rules = _stringList(raw['rules']);
    final examples = <DrillSentence>[];
    final rawExamples = raw['examples'];
    if (rawExamples is List) {
      for (final item in rawExamples) {
        final s = DrillSentence.tryParse(item);
        if (s != null) examples.add(s);
      }
    }
    if (overview.isEmpty && rules.isEmpty && examples.isEmpty) return null;
    return DrillGrammarIntro(
      overview: overview,
      rules: rules,
      examples: examples,
    );
  }
}

enum DrillResourceSource {
  premade('premade'),
  generated('generated'),
  cards('cards');

  const DrillResourceSource(this.id);
  final String id;

  static DrillResourceSource fromId(Object? raw) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    for (final source in values) {
      if (source.id == value) return source;
    }
    return DrillResourceSource.generated;
  }
}

const List<String> kDrillPosValues = [
  'noun',
  'verb',
  'adjective',
  'adverb',
  'expression',
  'other',
];

/// Maps loose model labels (and translations) to the small POS vocabulary used
/// to choose plausible distractors.
String normalizeDrillPos(Object? raw) {
  final value = raw is String ? raw.trim().toLowerCase() : '';
  if (value.isEmpty) return 'other';
  if (value.contains('adverb')) return 'adverb';
  if (value.contains('adjective')) return 'adjective';
  if (value.contains('verb')) return 'verb';
  if (value.contains('noun') || value.contains('pronoun')) return 'noun';
  if (value.contains('expression') ||
      value.contains('phrase') ||
      value.contains('interjection') ||
      value.contains('greeting') ||
      value.contains('particle')) {
    return 'expression';
  }
  return 'other';
}

/// Joins tokens into the natural target sentence. Japanese has no spaces
/// between words; other languages use single spaces and no space before
/// punctuation.
String joinDrillTokens(List<String> tokens, String targetLang) {
  if (targetLang.trim().toLowerCase() == 'ja') return tokens.join();
  return tokens
      .join(' ')
      .replaceAllMapped(RegExp(r'\s+([,.!?;:、。])'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
}

class DrillWord {
  const DrillWord({
    required this.word,
    required this.meaning,
    required this.pos,
    this.reading = '',
    this.meaningDistractors = const [],
    this.targetDistractors = const [],
  });

  final String word;
  final String meaning;
  final String pos;
  final String reading;

  /// Plausible but wrong native meanings generated for smarter choices.
  final List<String> meaningDistractors;

  /// Plausible but wrong target words generated for smarter choices.
  final List<String> targetDistractors;

  DrillWord copyWith({
    String? word,
    String? meaning,
    String? pos,
    String? reading,
    List<String>? meaningDistractors,
    List<String>? targetDistractors,
  }) => DrillWord(
    word: word ?? this.word,
    meaning: meaning ?? this.meaning,
    pos: pos ?? this.pos,
    reading: reading ?? this.reading,
    meaningDistractors: meaningDistractors ?? this.meaningDistractors,
    targetDistractors: targetDistractors ?? this.targetDistractors,
  );

  Map<String, dynamic> toJson() => {
    'word': word,
    'meaning': meaning,
    'pos': pos,
    if (reading.isNotEmpty) 'reading': reading,
    if (meaningDistractors.isNotEmpty)
      'meaningDistractors': meaningDistractors,
    if (targetDistractors.isNotEmpty)
      'targetDistractors': targetDistractors,
  };

  static DrillWord? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final word = _clean(
      (raw['word'] ?? raw['expression'] ?? raw['term'] ?? raw['target'])
          ?.toString(),
    );
    final meaning = _clean(
      (raw['meaning'] ?? raw['translation'] ?? raw['native'])?.toString(),
    );
    if (word.isEmpty || meaning.isEmpty) return null;
    return DrillWord(
      word: word,
      meaning: meaning,
      pos: normalizeDrillPos(raw['pos'] ?? raw['part_of_speech']),
      reading: _clean((raw['reading'] ?? raw['pronunciation'])?.toString()),
      meaningDistractors: _stringList(
        raw['meaningDistractors'] ?? raw['wrongMeanings'],
      ),
      targetDistractors: _stringList(
        raw['targetDistractors'] ?? raw['wrongWords'],
      ),
    );
  }
}

class DrillSentence {
  const DrillSentence({
    required this.target,
    required this.native,
    required this.tokens,
    this.topicWords = const [],
    this.speaker = '',
    this.nativeDistractors = const [],
    this.targetDistractors = const [],
  });

  final String target;
  final String native;
  final List<String> tokens;

  /// Topic words from the word list that appear in this sentence. When empty
  /// in the file, [DrillResource.topicWordsFor] computes it from the sentence
  /// and the word list; words not listed there are glue words.
  final List<String> topicWords;

  /// Optional speaker label for dialogue lines (e.g. "A"/"B").
  final String speaker;

  /// Plausible but wrong native translations generated for smarter choices.
  final List<String> nativeDistractors;

  /// Plausible but wrong target variants generated for smarter choices.
  final List<String> targetDistractors;

  DrillSentence copyWith({
    String? target,
    String? native,
    List<String>? tokens,
    List<String>? topicWords,
    String? speaker,
    List<String>? nativeDistractors,
    List<String>? targetDistractors,
  }) => DrillSentence(
    target: target ?? this.target,
    native: native ?? this.native,
    tokens: tokens ?? this.tokens,
    topicWords: topicWords ?? this.topicWords,
    speaker: speaker ?? this.speaker,
    nativeDistractors: nativeDistractors ?? this.nativeDistractors,
    targetDistractors: targetDistractors ?? this.targetDistractors,
  );

  Map<String, dynamic> toJson() => {
    'target': target,
    'native': native,
    'tokens': tokens,
    if (topicWords.isNotEmpty) 'topicWords': topicWords,
    if (speaker.isNotEmpty) 'speaker': speaker,
    if (nativeDistractors.isNotEmpty)
      'nativeDistractors': nativeDistractors,
    if (targetDistractors.isNotEmpty)
      'targetDistractors': targetDistractors,
  };

  static DrillSentence? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final target = _clean(raw['target']?.toString());
    final native = _clean(
      raw['native']?.toString() ?? raw['translation']?.toString(),
    );
    if (native.isEmpty) return null;
    final rawTokens = raw['tokens'] ?? raw['words'];
    var tokens = <String>[];
    if (rawTokens is List) {
      tokens = rawTokens
          .whereType<Object>()
          .map((t) => _clean(t.toString()))
          .where((t) => t.isNotEmpty)
          .toList();
    }
    if (tokens.isEmpty && target.isNotEmpty) {
      tokens = target.contains(RegExp(r'\s'))
          ? target.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList()
          : [target];
    }
    if (tokens.isEmpty) return null;
    final resolvedTarget = target.isNotEmpty ? target : tokens.join();
    final topicWords = _stringList(raw['topicWords']);
    return DrillSentence(
      target: resolvedTarget,
      native: native,
      tokens: tokens,
      topicWords: topicWords,
      speaker: _clean(raw['speaker']?.toString()).toUpperCase(),
      nativeDistractors: _stringList(
        raw['nativeDistractors'] ?? raw['wrongNative'],
      ),
      targetDistractors: _stringList(
        raw['targetDistractors'] ?? raw['wrongTarget'],
      ),
    );
  }
}

class DrillDialogue {
  const DrillDialogue({required this.lines});
  final List<DrillSentence> lines;

  Map<String, dynamic> toJson() => {
    'lines': [for (final l in lines) l.toJson()],
  };

  static DrillDialogue? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawLines = raw['lines'];
    if (rawLines is! List) return null;
    final lines = <DrillSentence>[];
    for (final item in rawLines) {
      final line = DrillSentence.tryParse(item);
      if (line != null) lines.add(line);
    }
    if (lines.length < 2) return null;
    return DrillDialogue(lines: lines);
  }
}

class DrillStory {
  const DrillStory({required this.lines});
  final List<DrillSentence> lines;

  Map<String, dynamic> toJson() => {
    'lines': [for (final l in lines) l.toJson()],
  };

  static DrillStory? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawLines = raw['lines'];
    if (rawLines is! List) return null;
    final lines = <DrillSentence>[];
    for (final item in rawLines) {
      final line = DrillSentence.tryParse(item);
      if (line != null) lines.add(line);
    }
    if (lines.length < 2) return null;
    return DrillStory(lines: lines);
  }
}

class DrillConjugation {
  const DrillConjugation({
    required this.word,
    required this.form,
    required this.label,
    this.reading = '',
    this.meaning = '',
  });

  /// Dictionary form of the verb.
  final String word;

  /// One common conjugated form (e.g. 食べます).
  final String form;

  /// Grammar label in the native language (e.g. "polite present").
  final String label;
  final String reading;
  final String meaning;

  Map<String, dynamic> toJson() => {
    'word': word,
    'form': form,
    'label': label,
    if (reading.isNotEmpty) 'reading': reading,
    if (meaning.isNotEmpty) 'meaning': meaning,
  };

  static DrillConjugation? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final word = _clean(raw['word']?.toString());
    final form = _clean(
      (raw['form'] ?? raw['conjugated'] ?? raw['conjugation'])?.toString(),
    );
    final label = _clean(
      (raw['label'] ?? raw['formLabel'] ?? raw['name'])?.toString(),
    );
    if (word.isEmpty || form.isEmpty || label.isEmpty) return null;
    return DrillConjugation(
      word: word,
      form: form,
      label: label,
      reading: _clean(raw['reading']?.toString()),
      meaning: _clean(
        (raw['meaning'] ?? raw['translation'] ?? raw['native'])?.toString(),
      ),
    );
  }
}

class DrillResource {
  const DrillResource({
    this.version = 2,
    this.mode = DrillMode.vocabulary,
    required this.topic,
    required this.level,
    required this.targetLang,
    required this.nativeLang,
    required this.source,
    required this.words,
    required this.sentences,
    this.dialogues = const [],
    this.stories = const [],
    this.conjugations = const [],
    this.grammarIntro,
    this.courseId = '',
    this.round = 1,
    this.completed = false,
  });

  final int version;
  final DrillMode mode;
  final String topic;
  final DrillLevel level;
  final String targetLang;
  final String nativeLang;
  final DrillResourceSource source;
  final List<DrillWord> words;
  final List<DrillSentence> sentences;
  final DrillGrammarIntro? grammarIntro;
  final List<DrillDialogue> dialogues;
  final List<DrillStory> stories;
  final List<DrillConjugation> conjugations;

  /// Course this lesson belongs to, empty for standalone lessons. Course
  /// lessons are shown only inside their course folder, not in the flat list.
  final String courseId;

  /// Drill round for this topic (1, 2, 3…). All rounds stay under the same
  /// topic in the UI; the round number only appears in the topic's drill list.
  final int round;
  final bool completed;

  DrillResource copyWith({
    int? version,
    DrillMode? mode,
    String? topic,
    DrillLevel? level,
    String? targetLang,
    String? nativeLang,
    DrillResourceSource? source,
    List<DrillWord>? words,
    List<DrillSentence>? sentences,
    List<DrillDialogue>? dialogues,
    List<DrillStory>? stories,
    List<DrillConjugation>? conjugations,
    DrillGrammarIntro? grammarIntro,
    String? courseId,
    int? round,
    bool? completed,
  }) => DrillResource(
    version: version ?? this.version,
    mode: mode ?? this.mode,
    topic: topic ?? this.topic,
    level: level ?? this.level,
    targetLang: targetLang ?? this.targetLang,
    nativeLang: nativeLang ?? this.nativeLang,
    source: source ?? this.source,
    words: words ?? this.words,
    sentences: sentences ?? this.sentences,
    dialogues: dialogues ?? this.dialogues,
    stories: stories ?? this.stories,
    conjugations: conjugations ?? this.conjugations,
    grammarIntro: grammarIntro ?? this.grammarIntro,
    courseId: courseId ?? this.courseId,
    round: round ?? this.round,
    completed: completed ?? this.completed,
  );

  bool matchesPair(LanguagePair pair) =>
      targetLang == pair.target && nativeLang == pair.native_;

  /// Topic words in [sentence] according to the resource's word list. A
  /// sentence may declare them explicitly; otherwise exact word occurrences
  /// are used. Everything else in the sentence is glue.
  List<String> topicWordsFor(DrillSentence sentence) {
    if (sentence.topicWords.isNotEmpty) return sentence.topicWords;
    final out = <String>[];
    for (final word in words) {
      if (word.word.isNotEmpty && sentence.target.contains(word.word)) {
        out.add(word.word);
      }
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    if (mode != DrillMode.vocabulary) 'mode': mode.id,
    'topic': topic,
    'level': level.id,
    'targetLang': targetLang,
    'nativeLang': nativeLang,
    'source': source.id,
    if (courseId.isNotEmpty) 'courseId': courseId,
    'round': round,
    'completed': completed,
    'words': [for (final w in words) w.toJson()],
    'sentences': [for (final s in sentences) s.toJson()],
    if (dialogues.isNotEmpty)
      'dialogues': [for (final d in dialogues) d.toJson()],
    if (stories.isNotEmpty) 'stories': [for (final s in stories) s.toJson()],
    if (conjugations.isNotEmpty)
      'conjugations': [for (final c in conjugations) c.toJson()],
    if (grammarIntro != null) 'grammarIntro': grammarIntro!.toJson(),
  };

  /// Parses a resource defensively. Returns null when the file does not carry
  /// at least a topic, a language pair and a usable word list.
  static DrillResource? tryParse(Object? decoded) {
    if (decoded is! Map) return null;
    final topic = _clean(decoded['topic']?.toString());
    final targetLang = _clean(
      (decoded['targetLang'] ?? decoded['target'] ?? decoded['language'])
          ?.toString(),
    ).toLowerCase();
    final nativeLang = _clean(
      (decoded['nativeLang'] ?? decoded['native'])?.toString(),
    ).toLowerCase();
    if (topic.isEmpty || targetLang.isEmpty || nativeLang.isEmpty) return null;

    final words = <DrillWord>[];
    final seenWords = <String>{};
    final rawWords = decoded['words'];
    if (rawWords is List) {
      for (final raw in rawWords) {
        final word = DrillWord.tryParse(raw);
        if (word == null) continue;
        final key = word.word.toLowerCase();
        if (!seenWords.add(key)) continue;
        words.add(word);
      }
    }
    final mode = DrillMode.fromId(decoded['mode']);
    // Grammar lessons have no word bank; their content is grammar sentences
    // plus a structured introduction.
    if (words.isEmpty && mode != DrillMode.grammar) return null;

    final sentences = <DrillSentence>[];
    final seenSentences = <String>{};
    final rawSentences = decoded['sentences'];
    if (rawSentences is List) {
      for (final raw in rawSentences) {
        final sentence = DrillSentence.tryParse(raw);
        if (sentence == null) continue;
        if (!seenSentences.add(sentence.target)) continue;
        sentences.add(sentence);
      }
    }
    final dialogues = <DrillDialogue>[];
    final rawDialogues = decoded['dialogues'];
    if (rawDialogues is List) {
      for (final raw in rawDialogues) {
        final d = DrillDialogue.tryParse(raw);
        if (d != null) dialogues.add(d);
      }
    }
    final stories = <DrillStory>[];
    final rawStories = decoded['stories'];
    if (rawStories is List) {
      for (final raw in rawStories) {
        final s = DrillStory.tryParse(raw);
        if (s != null) stories.add(s);
      }
    }
    final conjugations = <DrillConjugation>[];
    final rawConjs = decoded['conjugations'];
    if (rawConjs is List) {
      for (final raw in rawConjs) {
        final c = DrillConjugation.tryParse(raw);
        if (c != null) conjugations.add(c);
      }
    }
    final storedVersion = decoded['version'] is int
        ? decoded['version'] as int
        : 1;
    final legacyLevel = storedVersion < 2;
    return DrillResource(
      version: storedVersion >= 2 ? storedVersion : 2,
      mode: mode,
      topic: topic,
      level: DrillLevel.fromId(decoded['level'], legacy: legacyLevel),
      targetLang: targetLang,
      nativeLang: nativeLang,
      source: DrillResourceSource.fromId(decoded['source']),
      words: words,
      sentences: sentences,
      dialogues: dialogues,
      stories: stories,
      conjugations: conjugations,
      grammarIntro: DrillGrammarIntro.tryParse(decoded['grammarIntro']),
      courseId: _clean(decoded['courseId']?.toString()),
      round: decoded['round'] is int && (decoded['round'] as int) > 0
          ? decoded['round'] as int
          : 1,
      completed: decoded['completed'] == true,
    );
  }
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const <String>[];
  final out = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    final value = _clean(item?.toString());
    if (value.isEmpty) continue;
    final key = value.toLowerCase();
    if (!seen.add(key)) continue;
    out.add(value);
  }
  return out;
}

String _clean(String? value) => (value ?? '')
    // Stray separator pipes from model output must never leak into the UI
    // (including when loading older cached lessons).
    .replaceAll(RegExp(r'[|｜]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
