// Shows the placement and frequency distribution the injector now produces, so
// the shape is visible rather than inferred from a test name.
//
//   dart run tool/tag_demo_placement.dart
import 'dart:io';
import 'dart:math';
import 'package:kotoba/src/core/speech/reply_tags.dart';

const _replies = {
  'one sentence': 'Yeah, that sounds good to me',
  'two sentences': 'That is what I meant. Do you agree',
  'three sentences': 'One thing. Two thing. Three thing.',
  'five sentences':
      'A thing. B thing. C thing. D thing. E thing.',
  'japanese, 3': '今日はいい天気ですね。明日はどうします。どちらにしようか。',
};

void main() {
  const n = 2000;
  for (final e in _replies.entries) {
    var tagged = 0, one = 0, two = 0;
    final sp = splitSentences(e.value);
    final ends = <int, int>{};
    final tagUse = <String, int>{};
    for (var seed = 0; seed < n; seed++) {
      final out = injectReplyTags(e.value, random: Random(seed));
      if (out == e.value) continue;
      tagged++;
      final names =
          RegExp('<(breath|laugh|cough)>').allMatches(out).map((m) => m.group(1)!).toSet();
      if (names.length == 1) one++;
      if (names.length == 2) two++;
      for (final nm in names) {
        tagUse[nm] = (tagUse[nm] ?? 0) + 1;
      }
      // Count placement by looking for the ORIGINAL sentence end followed by a
      // tag. Matching on the split output instead cannot work: the sentence's
      // own text now contains the tag, so it no longer equals the original.
      for (var i = 0; i < sp.length; i++) {
        if (out.contains('${sp[i].text} <')) ends[i] = (ends[i] ?? 0) + 1;
      }
    }
    stdout.writeln('${e.key}  (${sp.length} sentences)');
    stdout.writeln('   tagged ${(tagged * 100 / n).toStringAsFixed(0)}% of replies'
        '   one tag ${(one * 100 / n).toStringAsFixed(0)}%'
        '   two tags ${(two * 100 / n).toStringAsFixed(0)}%');
    final pos = <String>[];
    for (var i = 0; i < sp.length; i++) {
      final role = i == 0 ? 'start ' : i == sp.length - 1 ? 'end   ' : 'inner$i';
      pos.add('$role ${((ends[i] ?? 0) * 100 / n).toStringAsFixed(0)}%');
    }
    stdout.writeln('   placement: ${pos.join("  ")}');
    final tu = tagUse.entries.map((x) => '${x.key} ${(x.value * 100 / n).toStringAsFixed(0)}%').join('  ');
    stdout.writeln('   tag mix : $tu');
    stdout.writeln('');
  }
}
