/// Defensive cleaning for text that is about to be SPOKEN or DISPLAYED.
///
/// Wire-format markers (`<speech>`, `</speech>`, `<json>`, `</json>`) and any
/// partial/attribute variants of them must never reach TTS or the screen, no
/// matter where the text came from. Living in its own tiny file (no
/// dependencies) so the speech service and the brain can both use it without
/// importing each other's components.
String cleanSpeechText(String text) {
  var t = text
      .replaceAll('<speech>', '')
      .replaceAll('</speech>', '')
      .replaceAll('<json>', '')
      .replaceAll('</json>', '');
  // Tolerant variants: `<speech `, `</speech\n`, `<Speech>`, attributes, and
  // partial tags split across stream chunks (the trailing `>`/leftovers are
  // then removed below).
  t = t.replaceAll(RegExp(r'</?(speech|json)[^>\n]*', caseSensitive: false), '');
  // Any remaining angle brackets are tag fragments — natural speech never uses
  // them (the master prompt forbids brackets), so drop them outright.
  t = t.replaceAll('<', '').replaceAll('>', '');
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}