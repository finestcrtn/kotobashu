// Turning pasted text into the small study pieces TextTutor pages through.
//
// Design goals:
//  * A NEWLINE is a hard boundary. Pasting lyrics gives one chunk per line.
//  * Within a line, whole sentences are the units (。！？!?… and . with a decimal
//    guard).
//  * Chunk size is one of four presets: Small = one sentence per chunk (never
//    split, whatever its length); Normal/Big/Huge = maximum characters per
//    chunk. Sentences are never cut mid-sentence: if a single sentence exceeds
//    the limit, that whole sentence becomes its own chunk.
library;

enum TextTutorChunkSize {
  small('small', 'Small', 'One sentence per chunk'),
  normal('normal', 'Normal', 'Up to 90 characters per chunk'),
  big('big', 'Big', 'Up to 180 characters per chunk'),
  huge('huge', 'Huge', 'Up to 360 characters per chunk');

  const TextTutorChunkSize(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  /// Character cap for normal/big/huge; null means "one sentence, any length".
  int? get maxChars => switch (this) {
    TextTutorChunkSize.small => null,
    TextTutorChunkSize.normal => 90,
    TextTutorChunkSize.big => 180,
    TextTutorChunkSize.huge => 360,
  };

  /// Small chunks are strictly one sentence each.
  bool get oneSentenceOnly => this == TextTutorChunkSize.small;

  static TextTutorChunkSize fromId(String? id) {
    for (final s in TextTutorChunkSize.values) {
      if (s.id == id) return s;
    }
    return TextTutorChunkSize.normal;
  }
}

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

List<TextTutorChunk> splitIntoTextTutorChunks(
  String text, {
  TextTutorChunkSize size = TextTutorChunkSize.normal,
}) {
  final source = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (source.trim().isEmpty) return const [];

  final chunks = <TextTutorChunk>[];

  void addChunk(String raw) {
    final t = raw.trim();
    if (t.isNotEmpty) {
      chunks.add(TextTutorChunk(index: chunks.length, text: t));
    }
  }

  final maxChars = size.maxChars;
  for (final rawLine in source.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final sentences = _splitSentences(line);
    if (sentences.isEmpty) continue;

    if (size.oneSentenceOnly || maxChars == null) {
      for (final s in sentences) {
        addChunk(s);
      }
      continue;
    }

    // Group whole sentences up to the character cap. Adding the next sentence
    // never cuts it: when it would overflow, the current chunk is emitted and
    // the whole sentence starts the next chunk (even if it alone is longer
    // than the cap).
    final current = StringBuffer();
    void emit() {
      addChunk(current.toString());
      current.clear();
    }

    for (final sentence in sentences) {
      if (current.isEmpty) {
        current.write(sentence);
        continue;
      }
      final currentLen = current.toString().trim().length;
      final nextLen = sentence.trim().length;
      if (currentLen + nextLen > maxChars) {
        emit();
        current.write(sentence);
      } else {
        current.write(sentence);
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
