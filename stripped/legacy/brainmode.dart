/// The three conversation modes of the brain.
///
/// Each mode injects its own instruction block (`references/modes/<name>.md`,
/// seeded from `prompts/modes.dart`) right after the master prompt. The master
/// stays common; only the active mode's block is present in a given request.
enum ChatMode {
  free('free'),
  roleplay('roleplay'),
  learn('learn');

  const ChatMode(this.wire);

  /// The value used on the wire (`"mode": ...`) and as the `<mode:...>` tag.
  final String wire;

  static ChatMode? fromWire(String? value) {
    if (value == null) return null;
    final t = value.trim().toLowerCase();
    for (final m in values) {
      if (m.wire == t) return m;
    }
    return null;
  }
}

/// Tries to detect the user's desired mode from natural language. Keywords in
/// both the target and native language; returns null when unclear (the model /
/// explicit buttons decide then).
///
/// Words are checked as substrings so inflection/particles don't matter.
ChatMode? detectMode(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return null;

  // ROLEPLAY: explicit "play a role / scenario" markers — NOT generic words
  // like "cafe"/"shop" that appear in everyday chat.
  if (_any(t, [
    'ごっこ', '演じ', 'ロールプレイ', 'roleplay', 'role-play',
    'pretend', 'act like', 'act as',
  ])) {
    return ChatMode.roleplay;
  }

  // LEARN: 勉強 / 練習 / 文法 / explain / drill / teach / why / なぜ / どうして /
  // review my mistakes / learn ...
  if (_any(t, [
    '勉強', '練習', '文法', '教えて', '説明', '解説', 'なぜ', 'どうして',
    'きますから', 'learn', 'teach', 'explain', 'drill', 'grammar', 'why',
    'mistakes', 'review', 'どういう意味', 'って何', 'means', 'translate',
    '翻訳', 'lesson', 'レッスン', 'quiz', 'クイズ',
  ])) {
    return ChatMode.learn;
  }

  return null;
}

bool _any(String t, List<String> needles) {
  for (final n in needles) {
    if (t.contains(n.toLowerCase())) return true;
  }
  return false;
}