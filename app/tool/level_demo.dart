// Prints the master prompt as the model would receive it, for each level, so the
// injection can be checked by eye without reading a log at a particular moment.
//
//   dart run tool/level_demo.dart
import 'dart:io';

import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/prompts/level_prompt.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';

void main() {
  final levels = parseLevels(
      File('assets/levels.json').readAsStringSync());
  stdout.writeln('levels loaded: ${levels.length}');
  for (final l in levels) {
    stdout.writeln('  ${l.level}. ${l.name}');
  }
  stdout.writeln('');
  stdout.writeln('placeholder in the shipped const: '
      '${masterPrompt.contains(kLevelPlaceholder)}');
  stdout.writeln('master prompt length: ${masterPrompt.length} chars');
  stdout.writeln('');

  for (var lv = kMinLevel; lv <= kMaxLevel; lv++) {
    final r = BrainContext.levelInjection(levels: levels, level: lv);
    final line = r.prompt
        .split('\n')
        .firstWhere((l) => l.contains(levelTextFor(levels, lv)!),
            orElse: () => '<<NOT FOUND>>');
    stdout.writeln('--- level $lv  (applied=${r.applied}, '
        'replaced=${r.replaced}, ${r.prompt.length} chars) ---');
    stdout.writeln(line);
    stdout.writeln('');
  }

  // The out-of-range case that used to inject nothing.
  final over = BrainContext.levelInjection(levels: levels, level: 99);
  stdout.writeln('level 99 -> applied=${over.applied} (clamped to '
      '${over.level})');
  final under = BrainContext.levelInjection(levels: levels, level: -3);
  stdout.writeln('level -3 -> applied=${under.applied} (clamped to '
      '${under.level})');
}
