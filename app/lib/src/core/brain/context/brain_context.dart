import '../prompts/level_prompt.dart';
import '../prompts/personality_prompt.dart';
import '../../prompts/prompt_system.dart';

/// Assembles the system prompt from the editable master prompt.
class BrainContext {
  static String build({
    List<LevelInfo> levels = const [],
    int level = kDefaultLevel,
    String? masterPromptOverride,
    String? personalityText,
  }) =>
      levelInjection(
        levels: levels,
        level: level,
        masterPromptOverride: masterPromptOverride,
        personalityText: personalityText,
      ).prompt;

  static LevelInjection levelInjection({
    List<LevelInfo> levels = const [],
    int level = kDefaultLevel,
    String? masterPromptOverride,
    String? personalityText,
  }) {
    final master = (masterPromptOverride != null &&
            masterPromptOverride.trim().isNotEmpty)
        ? masterPromptOverride
        : PromptRegistry.masterBase;
    final c = clampLevel(level);
    final withPersonality = injectPersonality(master, personalityText).prompt;
    return injectLevel(withPersonality, levelTextFor(levels, c), level: c);
  }
}
