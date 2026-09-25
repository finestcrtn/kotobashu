/// Assembles the system prompt. Currently just returns the master prompt.
/// Future: will inject user info, level, etc. from settings.
class BrainContext {
  static String build({
    required String userInfoMarkdown,
    String? masterPromptOverride,
  }) {
    return (masterPromptOverride != null && masterPromptOverride.trim().isNotEmpty)
        ? masterPromptOverride
        : 'Reply in Japanese.';
  }
}
