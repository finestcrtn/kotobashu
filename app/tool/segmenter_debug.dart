// Prints the splitter's output for two specific inputs, with the whitespace made
// visible, because the disagreement was a single trailing space and a boundary
// that was not being cut at all — neither of which is readable from a failure
// message that trims.
//
//   dart run tool/segmenter_debug.dart
import 'dart:io';

import '../lib/src/core/speech/tts_segmenter.dart';

void show(String label, String text) {
  stdout.writeln('$label');
  stdout.writeln('  input  : ${_vis(text)}');
  for (var i = 0; i < TtsSegmenter.segments(text).length; i++) {
    stdout.writeln('  seg $i  : ${_vis(TtsSegmenter.segments(text)[i])}');
  }
  stdout.writeln('');
}

/// Replaces spaces with a middle dot and marks the ends, so a trailing space is
/// impossible to miss.
String _vis(String s) =>
    '"${s.replaceAll(' ', '·')}${s.endsWith(' ') ? '·' : ''}"';

void main() {
  show('quote containing a full stop', 'He said "stop." and I did.');
  show('JP then EN, no space', 'これは本です.This is a book.');
  show('email', 'Напиши мне на test@example.com пожалуйста.');
  show('the real eng-jp shape',
      'Nice weather today. 今日はいい天気ですね。humid though.');
  show('5000-char word segments',
      'x' * 500); // short enough to print
}