// App-side gates for the "correct mistakes" tool.
//
// Two rules that the model cannot be trusted to enforce on its own:
//  * hidden, model-facing text (the roleplay initiator) is never learner input;
//  * a native-language sentence must not be sent to the proofreader as though
//    it were target-language input.
//
// Language identity comes from the bundled fastText lid.176 detector — the
// same one that labels TTS chunks — with a script-based floor when the model
// is not loaded or cannot separate two same-script languages. There are no
// hand-maintained word lists: they go stale, miss valid sentences, take up
// space, and silently change the behaviour of every tool that uses them.
library;

import '../speech/tts_language_labeler.dart';

/// The roleplay initiator reaches the send pipeline as [sent] while the user
/// only sees [shown]. A differing pair is the app's marker for hidden text.
bool shouldCorrectUserTurn({
  required bool hidden,
  required String sent,
  required String shown,
}) => !hidden && sent.trim() == shown.trim();

/// True when [text] plausibly contains the TARGET language rather than the
/// native one. The translate, explain and correction tools all use this gate.
bool hasTargetLanguageText({
  required String text,
  required String target,
  required String native,
}) =>
    TtsLanguageLabeler.shared.hasTarget(
      text,
      target: target,
      native: native,
    );
