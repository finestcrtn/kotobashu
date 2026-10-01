/// Text normalisation for the speech model.
///
/// The model is not a text reader, it is a voice, and it does not always treat
/// punctuation as silent. Measured with `tool/tts_punct_probe.dart` at sid=0,
/// speed 0.9, by synthesising the same sentence with and without its punctuation
/// and comparing durations — a spoken word costs real time, a pause costs almost
/// none:
///
/// | text                          | cost of the punctuation |
/// |-------------------------------|-------------------------|
/// | three full stops              | +172ms — a pause, fine  |
/// | a trailing full stop          | +0ms — ignored, fine    |
/// | `Work is just... boring.`     | **+681ms — spoken**     |
/// | `Я — водитель, ты — пассажир` | **+338ms — spoken**     |
/// | a lone `.` on its own         | **1514ms — spoken**     |
///
/// So sentence punctuation is left alone, because the pauses it produces are
/// what makes a reply sound like speech. What is removed is everything the model
/// can pronounce and a person never would: repeated stops, dashes, and the
/// decorative characters that ride along from a roleplay instruction.
///
/// This runs on the text handed to the MODEL only. The text on screen, the
/// karaoke reveal and the saved transcript keep their original punctuation,
/// because a full stop in a chat bubble is correct and a full stop in a chat
/// bubble is not read out.
library;

/// Strips characters the model would pronounce, keeping the pauses that make
/// speech sound like speech.
///
/// Called once per segment, immediately before synthesis.
String forSpeech(String text) {
  var t = text;
  // Repeated stops: an ellipsis is one long pause to a listener, but it is
  // measured at +681ms, which is the cost of saying it. One stop gives the same
  // pause for a fraction of the time.
  t = t.replaceAll(RegExp(r'\.{2,}'), '.');
  t = t.replaceAll('…', '.');
  t = t.replaceAll(RegExp(r'!{2,}'), '!');
  t = t.replaceAll(RegExp(r'\?{2,}'), '?');
  // Dashes. "Я — водитель" is a pause in Russian, but the model spends +338ms
  // on the character itself, and the sentence reads the same without it.
  t = t.replaceAll(RegExp(r'\s*[—–]\s*'), ' ');
  // Quotes and decorations. A voice has no quotation marks; they are read on
  // screen and never spoken.
  t = t.replaceAll(RegExp('[«»„‟“”‘’]'), '');
  t = t.replaceAll(RegExp(r'[*_~`#|\\^>+=]'), '');
  // Emoji and pictographs. None of them are words.
  t = t.replaceAll(
    RegExp('[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}\u{2190}-\u{21FF}\u{2B00}-\u{2BFF}]',
        unicode: true),
    ' ',
  );
  // CJK sentence punctuation. The ideographic full stop and comma are pauses in
  // Japanese and Chinese, exactly like a Latin full stop, and this app teaches
  // Japanese -- stripping them would make every sentence run into the next.
  t = t.replaceAll('。', '.').replaceAll('、', ',').replaceAll('！', '!')
      .replaceAll('？', '?');
  // Any stragglers that are not a letter, a digit, sentence punctuation or
  // whitespace. The model is multilingual and Cyrillic, CJK and Latin must all
  // survive, so this is a whitelist rather than a blacklist of "known" scripts.
  t = t.replaceAll(RegExp(r'[^\p{L}\p{N}\p{M} ,.!?;:\-]', unicode: true), '');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Nothing a voice can say. The segmenter drops such a segment anyway, but the
  // guarantee belongs here: a lone "." costs the model 1514ms of audio, so a
  // result with no letter or digit in it must never leave this function.
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(t)) return '';
  return t;
}
