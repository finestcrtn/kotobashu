// Turning pasted text into the small study pieces TextTutor pages through.
//
// Design goals, learned from real paste-ins (song lyrics and a Japanese book
// paragraph):
//  * A NEWLINE is a hard boundary. Pasting lyrics gives one chunk per line.
//  * Within a line, whole sentences are the units (。！？!?… and . with a decimal
//    guard). 1-2 average sentences or up to 3 short ones make a chunk.
//  * Very long sentences are broken at commas (、，,；;：:) or word gaps — never
//    in the middle of a word.
//  * Nothing is cut mid-sentence just to hit a number: an unbreakable run stays
//    whole.
library;

class TextTutorChunk {
  const TextTutorChunk({required this.index, required this.text});

  final int index;
  final String text;

  Map<String, dynamic> toJson() => {'index': index, 'text': text};

  factory TextTutorChunk.fromJson(Map<String, dynamic> json) => TextTutorChunk(
    index: (json['index'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
  );
}

/// A chunk normally stops as soon as it reaches this many characters, so it is
/// one average sentence, two shorter ones, or three very small ones.
const int kTextTutorMinChunkChars = 45;

/// Ceiling for a chunk. Sentences/single clauses above it are split at commas
/// or word gaps; an unbreakable run longer than this stays whole.
const int kTextTutorMaxChunkChars = 110;

/// Hard cap on sentences in one chunk: even tiny sentences never add a fourth.
const int kTextTutorMaxSentences = 3;

List<TextTutorChunk> splitIntoTextTutorChunks(
  String text, {
  int minChars = kTextTutorMinChunkChars,
  int maxChars = kTextTutorMaxChunkChars,
  int maxSentences = kTextTutorMaxSentences,
}) {
  final source = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (source.trim().isEmpty) return const [];

  final chunks = <TextTutorChunk>[];

  void addChunk(String raw) {
    final t = raw.trim();
    if (t.isNotEmpty) chunks.add(TextTutorChunk(index: chunks.length, text: t));
  }

  for (final rawLine in source.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;

    // Sentence units, then break any over-long sentence at commas/word gaps.
    final pieces = <String>[];
    for (final sentence in _splitSentences(line)) {
      if (sentence.length <= maxChars) {
        pieces.add(sentence);
      } else {
        pieces.addAll(_splitLongSentence(sentence, maxChars));
      }
    }

    final current = StringBuffer();
    var sentenceCount = 0;

    void emit() {
      addChunk(current.toString());
      current.clear();
      sentenceCount = 0;
    }

    for (final piece in pieces) {
      if (current.isNotEmpty && current.length + piece.length > maxChars) {
        emit();
      }
      current.write(piece);
      sentenceCount++;
      if (sentenceCount >= maxSentences ||
          current.length >= minChars ||
          current.length >= maxChars) {
        emit();
      }
    }
    emit();
  }
  return chunks;
}

/// Splits one line into whole sentences. A closing quote/bracket stays with the
/// sentence it closes, and the gap after the terminator travels with it so
/// joining pieces rebuilds the line's spacing.
List<String> _splitSentences(String line) {
  final out = <String>[];
  final buf = StringBuffer();
  var i = 0;
  while (i < line.length) {
    final c = line.codeUnitAt(i);
    buf.writeCharCode(c);
    if (!_isTerminatorAt(line, i)) {
      i++;
      continue;
    }
    while (i + 1 < line.length && _isClosing(line.codeUnitAt(i + 1))) {
      i++;
      buf.writeCharCode(line.codeUnitAt(i));
    }
    while (i + 1 < line.length && _isGap(line.codeUnitAt(i + 1))) {
      i++;
      buf.writeCharCode(line.codeUnitAt(i));
    }
    out.add(buf.toString());
    buf.clear();
    i++;
  }
  final tail = buf.toString();
  if (tail.trim().isNotEmpty) out.add(tail);
  return out;
}

bool _isTerminatorAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if (c == 0x2E &&
      i > 0 &&
      i + 1 < s.length &&
      _isDigit(s.codeUnitAt(i - 1)) &&
      _isDigit(s.codeUnitAt(i + 1))) {
    return false; // decimal point
  }
  return c == 0x3002 || // 。
      c == 0xFF01 || // ！
      c == 0xFF1F || // ？
      c == 0xFF0E || // ．
      c == 0x21 || // !
      c == 0x3F || // ?
      c == 0x2E || // .
      c == 0x2026; // …
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

bool _isGap(int c) => c == 0x20 || c == 0x09 || c == 0x3000;

bool _isClosing(int c) =>
    c == 0x201D || // ”
    c == 0x300D || // 」
    c == 0x300F || // 』
    c == 0x3009 || // 〉
    c == 0x3011 || // 】
    c == 0xFF09 || // ）
    c == 0x29 || // )
    c == 0x5D || // ]
    c == 0x22; // "

bool _isCommaLike(int c) =>
    c == 0x3001 || // 、
    c == 0xFF0C || // ，
    c == 0x2C || // ,
    c == 0xFF1B || // ；
    c == 0x3B || // ;
    c == 0xFF1A || // ：
    c == 0x3A || // :
    c == 0x2014 || // —
    c == 0x2013; // –

/// Breaks an over-long sentence at commas, then at word gaps if it still does
/// not fit. A CJK run with neither boundary is kept whole (never cut a word).
List<String> _splitLongSentence(String sentence, int maxChars) {
  final clauses = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < sentence.length; i++) {
    final c = sentence.codeUnitAt(i);
    buf.writeCharCode(c);
    if (_isCommaLike(c)) {
      clauses.add(buf.toString());
      buf.clear();
    }
  }
  final rest = buf.toString();
  if (rest.trim().isNotEmpty) clauses.add(rest);

  final grouped = <String>[];
  final current = StringBuffer();
  void emit() {
    final t = current.toString().trim();
    if (t.isNotEmpty) grouped.add(t);
    current.clear();
  }

  for (final clause in clauses) {
    if (current.isNotEmpty && current.length + clause.length > maxChars) {
      emit();
    }
    if (clause.length > maxChars && current.isEmpty) {
      grouped.addAll(_splitAtWordGaps(clause, maxChars));
      continue;
    }
    current.write(clause);
    if (current.length >= maxChars) emit();
  }
  emit();
  return grouped.length <= 1 && sentence.length > maxChars
      ? _splitAtWordGaps(sentence, maxChars)
      : grouped;
}

List<String> _splitAtWordGaps(String text, int maxChars) {
  if (!text.contains(' ')) return [text.trim()];
  final words = text.trim().split(RegExp(r'\s+'));
  final out = <String>[];
  final current = StringBuffer();
  for (final word in words) {
    if (current.isEmpty) {
      current.write(word);
      continue;
    }
    if (current.length + 1 + word.length > maxChars) {
      out.add(current.toString());
      current
        ..clear()
        ..write(word);
    } else {
      current
        ..write(' ')
        ..write(word);
    }
  }
  if (current.isNotEmpty) out.add(current.toString());
  return out;
}
