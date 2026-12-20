// Turning pasted text into the small study pieces TextTutor pages through.
//
// Design goals:
//  * Lines/sentences are the units (。！？!?… and . with a decimal guard).
//  * Chunk size is one of four presets: Small = one line/sentence per chunk
//    (never split, whatever its length); Normal/Big/Huge = maximum characters
//    per chunk. Larger presets group multiple lyric lines into one chunk, with
//    newlines preserved inside the chunk. Sentences are never cut mid-sentence:
//    if a single sentence exceeds the limit, that whole sentence becomes its
//    own chunk.
library;

enum TextTutorChunkSize {
  small('small', 'Small', 'One sentence / lyric line per chunk'),
  normal('normal', 'Normal', 'Up to 100 characters per chunk'),
  big('big', 'Big', 'Up to 200 characters per chunk'),
  huge('huge', 'Huge', 'Up to 400 characters per chunk');

  const TextTutorChunkSize(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  /// Character cap for normal/big/huge; null means "one sentence, any length".
  int? get maxChars => switch (this) {
    TextTutorChunkSize.small => null,
    TextTutorChunkSize.normal => 100,
    TextTutorChunkSize.big => 200,
    TextTutorChunkSize.huge => 400,
  };

  /// Small chunks are strictly one sentence each.
  bool get oneSentenceOnly => this == TextTutorChunkSize.small;

  static TextTutorChunkSize fromId(String? id) {
    for (final s in TextTutorChunkSize.values) {
      if (s.id == id) return s;
    }
    return TextTutorChunkSize.small;
  }
}

class TextTutorChunk {
  const TextTutorChunk({
    required this.index,
    required this.text,
    this.startMs,
    this.endMs,
  });

  final int index;
  final String text;

  /// Optional video timing for subtitle-derived chunks (null for text chunks).
  final int? startMs;
  final int? endMs;

  bool get isTimed => startMs != null && endMs != null;

  Map<String, dynamic> toJson() => {
    'index': index,
    'text': text,
    if (startMs != null) 'startMs': startMs,
    if (endMs != null) 'endMs': endMs,
  };

  factory TextTutorChunk.fromJson(Map<String, dynamic> json) => TextTutorChunk(
    index: (json['index'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
    startMs: (json['startMs'] as num?)?.toInt(),
    endMs: (json['endMs'] as num?)?.toInt(),
  );
}

/// Extra video playback time before and after a timed chunk's subtitle range.
/// Subtitle timings often run slightly tight, so a word shown in this chunk can
/// otherwise be heard in the next/previous chunk while playing. Adjust these
/// two values freely — one place controls both preview and end-pause timing.
const int kTextTutorVideoPadStartMs = 1000;
const int kTextTutorVideoPadEndMs = 1000;

/// Index of the timed chunk that a video position belongs to: the last chunk
/// whose (unpadded) start is at or before [timeMs], clamped to the list.
int chunkIndexForVideoTime(List<TextTutorChunk> chunks, int timeMs) {
  if (chunks.isEmpty) return 0;
  var index = 0;
  for (var i = 0; i < chunks.length; i++) {
    final start = chunks[i].startMs;
    if (start == null) continue;
    if (timeMs >= start) {
      index = i;
    } else {
      break;
    }
  }
  return index;
}

/// Effective playback range for a timed chunk, including the padding above and
/// clamped at the start of the video.
({int startMs, int endMs}) videoPlaybackRange(TextTutorChunk chunk) {
  final start = chunk.startMs ?? 0;
  final end = chunk.endMs ?? start;
  final paddedStart = start - kTextTutorVideoPadStartMs;
  return (
    startMs: paddedStart < 0 ? 0 : paddedStart,
    endMs: end + kTextTutorVideoPadEndMs,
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

  // Build ordered sentence units, each remembering which source line it came
  // from so a multi-line chunk can rebuild the newlines between lyric lines.
  final lines = source.split('\n');
  final units = <(int lineIndex, String text)>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    for (final sentence in _splitSentences(line)) {
      if (sentence.trim().isNotEmpty) units.add((i, sentence));
    }
  }
  if (units.isEmpty) return const [];

  if (size.oneSentenceOnly) {
    for (final unit in units) {
      addChunk(unit.$2);
    }
    return chunks;
  }

  final maxChars = size.maxChars!;
  final current = StringBuffer();
  int? currentLine;
  int currentLen = 0;

  void emit() {
    addChunk(current.toString());
    current.clear();
    currentLine = null;
    currentLen = 0;
  }

  for (final unit in units) {
    final lineIndex = unit.$1;
    final piece = unit.$2;
    final pieceLen = piece.trim().length;
    final lineBreakCost = current.isEmpty
        ? 0
        : (lineIndex != currentLine ? 1 : 0);
    if (current.isNotEmpty &&
        currentLen + lineBreakCost + pieceLen > maxChars) {
      emit();
    }
    if (current.isNotEmpty) {
      if (lineIndex != currentLine) {
        current.write('\n');
        currentLen += 1;
      }
      current.write(piece);
    } else {
      current.write(piece);
    }
    currentLine = lineIndex;
    currentLen += pieceLen;
  }
  emit();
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
