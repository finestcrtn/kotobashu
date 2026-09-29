import '../prompts/prompts.dart';
import '../prompts/level_prompt.dart';

/// Assembles the system prompt from the editable master prompt.
///
/// The master prompt is the user's file, `references/master.md`, and it carries
/// a literal `{level}` placeholder. This class is the single place where that
/// placeholder is resolved, so the level can never be resolved twice, or
/// resolved differently by two callers.
class BrainContext {
  /// Builds the system prompt.
  ///
  /// [masterPromptOverride] is the live edited file; when it is absent or blank
  /// the shipped const is used, so a wiped references directory still produces a
  /// working prompt.
  ///
  /// [level] selects the description from [levels], clamped to
  /// [kMinLevel]..[kMaxLevel]. [levels] may be empty — see [levelInjection] for
  /// what the caller can then report.
  static String build({
    List<LevelInfo> levels = const [],
    int level = kDefaultLevel,
    String? masterPromptOverride,
  }) =>
      levelInjection(
        levels: levels,
        level: level,
        masterPromptOverride: masterPromptOverride,
      ).prompt;

  /// The same work, returning the full result so a caller can log whether the
  /// level text actually reached the prompt.
  ///
  /// Separate from [build] because a missing `{level}` must be visible: a prompt
  /// that quietly has no level in it looks exactly like a prompt whose level
  /// wording is simply not doing much, and the difference is impossible to spot
  /// from the model's replies.
  static LevelInjection levelInjection({
    List<LevelInfo> levels = const [],
    int level = kDefaultLevel,
    String? masterPromptOverride,
  }) {
    final master = (masterPromptOverride != null &&
            masterPromptOverride.trim().isNotEmpty)
        ? masterPromptOverride
        : masterPrompt;
    // Clamp BEFORE the lookup, not just for the report. Clamping only the
    // reported value means a stored level of 99 looks up a level 99 that does
    // not exist, finds nothing, and silently injects no level at all — the
    // exact invisible failure the clamp exists to prevent.
    final c = clampLevel(level);
    return injectLevel(master, levelTextFor(levels, c), level: c);
  }
}
