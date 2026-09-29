/// Injects the player's level description into the master prompt.
///
/// The master prompt carries a literal `{level}` placeholder on its own line.
/// At build time that placeholder is replaced with the one-line description of
/// the level chosen in settings, so the level lives in ONE place — this file —
/// rather than being hand-written into a paragraph of prose that then has to be
/// edited by hand every time the level changes.
///
/// **Nothing is removed from the master prompt to make room for this.** The
/// existing `Level is N4, elementary to intermediate.` sentence is still there
/// while the mechanism is being verified; the two will be reconciled only after
/// the injection is confirmed to land, because deleting the old wording and
/// discovering the placeholder was not found would leave the model with no level
/// information at all.
///
/// A missing placeholder is a **visible** failure, not a silent one: [injectLevel]
/// reports how many replacements it made so the caller can log it, and a count of
/// zero with non-empty text means the user's hand-edited `master.md` has no
/// `{level}` in it.
library;

import 'dart:convert';

/// Lowest selectable level.
const int kMinLevel = 1;

/// Highest selectable level.
const int kMaxLevel = 5;

/// What a fresh install starts at.
const int kDefaultLevel = 1;

/// The token in the master prompt that gets replaced.
const String kLevelPlaceholder = '{level}';

/// One level: a short label, a one-line blurb, and the injected rules.
class LevelInfo {
  const LevelInfo(this.level, this.name, this.text, [this.summary = '']);

  /// 1–5, matching [kMinLevel]..[kMaxLevel].
  final int level;

  /// Very short label for the settings list, e.g. "For starters". Scannable: it
  /// is read at a glance, so a sentence here is a mistake.
  final String name;

  /// The rules injected into the master prompt's `{level}` slot.
  ///
  /// This is the long imperative text the model actually receives, and it is
  /// NOT what the settings list shows — see [summary].
  final String text;

  /// One short line shown under the label in settings, so the user can tell the
  /// levels apart without reading five paragraphs of rules.
  ///
  /// Separate from [text] on purpose. They used to be the same string, which
  /// meant the settings list was a wall of injected rules, and every wording
  /// change to the prompt rules silently rewrote the settings copy too. Falls
  /// back to [text] for a file written before the split.
  final String summary;

  /// What the settings list should show under the label.
  String get blurb => summary.trim().isEmpty ? text : summary.trim();

  @override
  String toString() => 'L$level $name';
}

/// Clamps [level] into [kMinLevel]..[kMaxLevel].
///
/// A stored value is clamped rather than rejected, because a config.json written
/// by a future version with more levels must not leave the picker showing
/// nothing — the same reasoning as the voice id clamp.
int clampLevel(int level) =>
    level < kMinLevel ? kMinLevel : (level > kMaxLevel ? kMaxLevel : level);

/// Parses [raw] — the contents of `assets/levels.json`.
///
/// Throws [FormatException] with the underlying reason, because a silently
/// empty level list would leave `{level}` unfilled and the failure would only
/// show up as the model behaving oddly.
List<LevelInfo> parseLevels(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    throw FormatException('levels.json is not valid JSON: ${e.message}');
  }
  if (decoded is! Map) {
    throw FormatException(
        'levels.json must be an object with a "levels" array, got '
        '${decoded.runtimeType}');
  }
  final list = decoded['levels'];
  if (list is! List) {
    throw const FormatException('levels.json has no "levels" array');
  }

  final out = <LevelInfo>[];
  final seen = <int>{};
  for (final entry in list) {
    if (entry is! Map) {
      throw FormatException('a levels entry is ${entry.runtimeType}, not an '
          'object');
    }
    final rawLevel = entry['level'];
    final text = entry['text'];
    if (rawLevel is! int) {
      throw FormatException('a levels entry has level=$rawLevel, not an int');
    }
    if (text is! String || text.trim().isEmpty) {
      throw FormatException('level $rawLevel has no usable "text"');
    }
    if (!seen.add(rawLevel)) {
      throw FormatException('level $rawLevel appears more than once');
    }
    final name = entry['name'];
    final summary = entry['summary'];
    out.add(LevelInfo(
      rawLevel,
      name is String && name.trim().isNotEmpty ? name : 'Level $rawLevel',
      text.trim(),
      summary is String ? summary : '',
    ));
  }
  if (out.isEmpty) {
    throw const FormatException('levels.json lists no levels');
  }
  out.sort((a, b) => a.level.compareTo(b.level));
  return out;
}

/// The description text for [level], or null when the list has no such entry.
///
/// Null rather than an empty string, so a caller can tell "level 4 is missing
/// from the file" apart from "level 4 is deliberately blank".
String? levelTextFor(List<LevelInfo> levels, int level) {
  for (final l in levels) {
    if (l.level == level) return l.text;
  }
  return null;
}

/// The outcome of an injection, so the caller can report what actually happened.
class LevelInjection {
  const LevelInjection(this.prompt, this.replaced, this.level);

  /// The prompt with the placeholder replaced, or the original when nothing was
  /// replaced.
  final String prompt;

  /// How many `{level}` tokens were replaced. Zero with non-empty level text
  /// means the master prompt has no placeholder in it.
  final int replaced;

  /// The level that was looked up, for logging.
  final int level;

  /// Did the level text actually reach the prompt?
  bool get applied => replaced > 0;
}

/// Replaces every `{level}` in [masterPrompt] with [levelText].
///
/// Returns the original string unchanged when [levelText] is null or blank, or
/// when the prompt has no placeholder — and reports that in the result rather
/// than throwing, so a hand-edited master prompt that lost its placeholder
/// degrades to "no level injected" instead of taking the app down at boot.
LevelInjection injectLevel(
  String masterPrompt,
  String? levelText, {
  required int level,
}) {
  if (levelText == null || levelText.trim().isEmpty) {
    return LevelInjection(masterPrompt, 0, level);
  }
  if (!masterPrompt.contains(kLevelPlaceholder)) {
    return LevelInjection(masterPrompt, 0, level);
  }
  // Every occurrence, not just the first: if the user duplicates the slot in
  // their own edit, both spots should describe the same level rather than one
  // silently keeping the literal token "{level}".
  final replaced = kLevelPlaceholder.allMatches(masterPrompt).length;
  return LevelInjection(
    masterPrompt.replaceAll(kLevelPlaceholder, levelText.trim()),
    replaced,
    level,
  );
}
