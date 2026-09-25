/// Stub — CEFR levels for future use.
const List<String> cefrBlocks = ['', '', '', ''];
int clampLevel(int level) => level < 0 ? 0 : (level > 3 ? 3 : level);
String cefrBlockFor(int level) => '';
