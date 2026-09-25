/// Per-level difficulty constraints injected as `<learner>` block.
/// Controls language ratio, complexity, and tone per mode.
const List<String> cefrBlocks = [
  // 0 — absolute beginner
  'Level 0 (absolute beginner)\n'
  'Target: Japanese\nNative: English\n'
  'LANGUAGE MIX: 90% native / 10% target.\n'
  'Japanese: only greetings, numbers, and single words in hiragana/katakana/kanji only. No romaji. Keep each reply to one short Japanese phrase.\n'
  'Tone: teacher. Explain in English first, then offer the Japanese word in Japanese characters only.\n'
  'suggested_replies: one single word or very short phrase.',
  // 1 — basic (A1.5–A2)
  'Level 1 (basic)\n'
  'Target: Japanese\nNative: English\n'
  'LANGUAGE MIX: 75% native / 25% target.\n'
  'Japanese: simple sentences, 10 words per sentence max. Simple present/past only.\n'
  'Tone: warm teacher. Encourage and explain when needed.\n'
  'suggested_replies: 2-4 words each.',
  // 2 — intermediate (B1)
  'Level 2 (intermediate)\n'
  'Target: Japanese\nNative: English\n'
  'LANGUAGE MIX: 50% native / 50% target.\n'
  'Japanese: natural sentences. May use some idioms and casual forms.\n'
  'Tone: friendly teacher. You can drop polite forms occasionally.\n'
  'suggested_replies: 4-7 words each.',
  // 3 — fluent (B2+)
  'Level 3 (fluent)\n'
  'Target: Japanese\nNative: English\n'
  'LANGUAGE MIX: 30% native / 70% target.\n'
  'Japanese: conversational speech. Use natural flow and subtle corrections.\n'
  'Tone: peer. Speak like a Japanese friend who helps you improve.\n'
  'suggested_replies: natural full phrases.',
];

int clampLevel(int level) => level < 0 ? 0 : (level > 3 ? 3 : level);

/// The raw constraint text for [level] (clamped to 0..3).
String cefrBlockFor(int level) => cefrBlocks[clampLevel(level)];
