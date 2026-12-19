// Turning pasted text into the chunks Decode pages through.
//
// The one hard rule: NEVER cut mid-sentence. A chunk is one sentence or a run of
// whole sentences. If a single sentence is longer than the target size, it is a
// chunk on its own — oversized is fine, truncated is not. This mirrors how
// subtitles behave, and it is why sentence boundaries are found BEFORE any
// size decision is made.
library;

class DecodeChunk {
  const DecodeChunk({required this.index, required this.text});

  final int index;
  final String text;

  Map<String, dynamic> toJson() => {'index': index, 'text': text};

  factory DecodeChunk.fromJson(Map<String, dynamic> json) => DecodeChunk(
    index: (json['index'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
  );
}

/// Default minimum characters per chunk. A sentence below it pulls in the next
/// whole sentence; a sentence above it is still shown in full.
const int kDecodeMinChunkChars = 240;

List<DecodeChunk> splitIntoDecodeChunks(
  String text, {
  int minChars = kDecodeMinChunkChars,
}) {
  final source = text.replaceAll('\r\n', '\n').trim();
  if (source.isEmpty) return const [];

  final sentences = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < source.length; i++) {
    final c = source.codeUnitAt(i);
    buf.writeCharCode(c);
    if (_terminatorLength(source, i) == 0) continue;

    // A closing quote/bracket belongs to the sentence it closes.
    while (i + 1 < source.length && _isClosingQuote(source.codeUnitAt(i + 1))) {
      i++;
      buf.writeCharCode(source.codeUnitAt(i));
    }
    // The gap AFTER a terminator travels with the sentence it follows, so
    // concatenating sentences rebuilds the original spacing exactly.
    while (i + 1 < source.length && _isGap(source.codeUnitAt(i + 1))) {
      i++;
      buf.writeCharCode(source.codeUnitAt(i));
    }
    sentences.add(buf.toString());
    buf.clear();
  }
  final tail = buf.toString();
  if (tail.trim().isNotEmpty) sentences.add(tail);
  if (sentences.isEmpty) return const [];

  final chunks = <DecodeChunk>[];
  final current = StringBuffer();
  for (final sentence in sentences) {
    current.write(sentence);
    if (current.length >= minChars) {
      chunks.add(DecodeChunk(index: chunks.length, text: current.toString()));
      current.clear();
    }
  }
  if (current.toString().trim().isNotEmpty) {
    chunks.add(DecodeChunk(index: chunks.length, text: current.toString()));
  }
  return chunks;
}

int _terminatorLength(String text, int i) {
  final c = text.codeUnitAt(i);
  // A dot between two digits is a decimal point, not a sentence end.
  if (c == 0x2E &&
      i > 0 &&
      i + 1 < text.length &&
      _isDigit(text.codeUnitAt(i - 1)) &&
      _isDigit(text.codeUnitAt(i + 1))) {
    return 0;
  }
  return _isTerminator(c) ? 1 : 0;
}

bool _isTerminator(int c) =>
    c == 0x3002 || // 。
    c == 0xFF01 || // ！
    c == 0xFF1F || // ？
    c == 0x21 || // !
    c == 0x3F || // ?
    c == 0x2E || // .
    c == 0x2026 || // …
    c == 0x0A; // newline

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

bool _isGap(int c) => c == 0x20 || c == 0x09 || c == 0x3000 || c == 0x0A;

bool _isClosingQuote(int c) =>
    c == 0x201D || // ”
    c == 0x300D || // 」
    c == 0x300F || // 』
    c == 0xFF09 || // ）
    c == 0x29 || // )
    c == 0x22; // "
