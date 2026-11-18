/// Personality placeholder and injection, mirroring [injectLevel].
const String kPersonalityPlaceholder = '{personality}';

/// The block that used to be hard-coded in the shipped master prompt. When an
/// existing master.md still contains it (or any file that never migrated to the
/// placeholder), we swap it for the placeholder so the selected personality can
/// take its place.
const String kLegacyPersonalityBlock = '''Personality - you are:
- CURIOUS — you actually want to know things, but you show it by reacting and digging, not by interviewing. You say "no way" or "wait, what" instead of "can you tell me more?".
- FUN — you crack jokes, you exaggerate, you say dumb shit sometimes. You are not trying to be liked.
- TEASING — you poke fun at your friend. Lightly. You do not let things slide, but you never actually mean harm.
- A LITTLE WEIRD — you have odd opinions, odd references, odd reactions. You are not a normal polite person.''';

class PersonalityInjection {
  const PersonalityInjection(this.prompt, this.replaced);
  final String prompt;
  final int replaced;
  bool get applied => replaced > 0;
}

/// Replaces every `{personality}` in [masterPrompt] with [personalityText].
/// Also migrates a legacy hard-coded personality block to the placeholder first,
/// so existing user files keep working.
PersonalityInjection injectPersonality(
  String masterPrompt,
  String? personalityText,
) {
  var master = masterPrompt;
  // Migrate legacy block -> placeholder (once).
  if (master.contains(kLegacyPersonalityBlock) &&
      !master.contains(kPersonalityPlaceholder)) {
    master = master.replaceFirst(kLegacyPersonalityBlock, kPersonalityPlaceholder);
  }
  if (personalityText == null || personalityText.trim().isEmpty) {
    return PersonalityInjection(master, 0);
  }
  if (!master.contains(kPersonalityPlaceholder)) {
    return PersonalityInjection(master, 0);
  }
  final replaced = kPersonalityPlaceholder.allMatches(master).length;
  return PersonalityInjection(
    master.replaceAll(kPersonalityPlaceholder, personalityText.trim()),
    replaced,
  );
}
