// Proves a pack switch end to end on a REAL temp references directory.
//
// The registry tests prove a pack can be discovered and selected. They do NOT
// prove that selecting one changes the prompt the model is sent, which is the
// entire point and the thing that silently fails: the picker writes config, the
// resolver re-attaches, every read still returns the old file, and nothing looks
// wrong anywhere.
//
// So this drives the same sequence the app does — resolve from a config id,
// attach, read each prompt by role, read the levels — against a pair the user
// wrote, and prints what the model would actually receive.
//
//   dart run tool/pack_switch_sim.dart
import 'dart:io';

import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';

const _ru = {
  'master.md': 'Ты — Котоба, настоящий друг, с которым я учу русский.\n'
      'Отвечай ТОЛЬКО на русском. Никогда не добавляй транслитерацию.',
  'suggest.md': 'Suggest short replies in Russian.',
  'translate.md': 'Translate each Russian portion into English, in place.',
  'correct.md': 'You are a strict Russian proofreader. Explain EVERY mistake.',
};

const _ruLevels = '{"levels":[{"level":1,"name":"Beginner",'
    '"text":"Use only present-tense verbs and the most common 300 words.",'
    '"summary":"Present tense","blurb":"simple"},'
    '{"level":3,"name":"Upper-intermediate",'
    '"text":"You may use subjunctive II and rare vocabulary.",'
    '"summary":"Subjunctive","blurb":"hard"}]}';

Future<void> main(List<String> argv) async {
  final root = await Directory.systemTemp.createTemp('pack_switch');
  final refs = '${root.path}/references';
  await Directory(refs).create(recursive: true);
  stdout.writeln('references dir: $refs');
  stdout.writeln('');

  // --- a fresh install: the shipped pack ---
  final registry = PairRegistry(refs);
  final boot = PairRegistry.resolve(null);
  final ja = PackResolver(refs, pack: boot);
  await ja.attach(levelSeed: await _seed());
  stdout.writeln('FRESH INSTALL, default config (no pair stored)');
  stdout.writeln('  pack          ${ja.pack.id}  shipped=${ja.pack.shipped}');
  final jaMaster = await ja.prompt('master');
  stdout.writeln('  master.md     ${jaMaster.length} chars, '
      'romaji rule: ${jaMaster.contains("NEVER add romaji")}');
  stdout.writeln('  levels        ${(await ja.levels()).map((l) => l.name).join(", ")}');
  stdout.writeln('');

  // --- the user creates a ru pack ---
  final created = await registry.createCustom(target: 'ru', native: 'en');
  if (created == null) throw StateError('createCustom refused ru-en');
  stdout.writeln('CUSTOM PACK CREATED (skeleton, every file a TODO stub)');
  final skeleton = Directory('${refs}/ru-en').listSync().whereType<File>()
      .map((f) => f.uri.pathSegments.last).toList()..sort();
  stdout.writeln('  files: ${skeleton.join(", ")}');
  final stub = PairRegistry.isSkeleton(
      File('${refs}/ru-en/master.md').readAsStringSync());
  stdout.writeln('  master.md is a stub: $stub');
  stdout.writeln('  has Japanese prompt text: '
      '${File('${refs}/ru-en/master.md').readAsStringSync().contains("NEVER add romaji")}');
  var ruEntry = (await PairRegistry(refs).discover()).firstWhere((a) => a.id == 'ru-en');
  stdout.writeln('  unfinished: ${!ruEntry.isComplete}, still TODO: '
      '${ruEntry.missing.join(", ")}');
  stdout.writeln('');

  // --- used as-is, before a single file is written ---
  final halfDone = PackResolver(
    refs,
    pack: PairRegistry.resolve('ru-en'),
    fallbackPack: LanguagePack.fallback,
  )..useSkeletonPredicate(PairRegistry.isSkeleton);
  await halfDone.attach(levelSeed: null);
  stdout.writeln('SELECTED WITH NOTHING WRITTEN');
  stdout.writeln('  master.md is the stub text: '
      '${(await halfDone.prompt('master')).startsWith("TODO")}');
  stdout.writeln('  -> the app falls back to eng-jp, so it still works');
  stdout.writeln('  roles falling back: ${(await halfDone.fallingBackRoles()).join(", ")}');
  stdout.writeln('');

  // --- the user creates a ru pack and writes its four prompts ---
  for (final e in _ru.entries) {
    await File('$refs/ru-en/${e.key}').writeAsString(e.value);
  }
  await File('$refs/ru-en/levels.json').writeAsString(_ruLevels);
  final afterFiles = (await registry.discover())
      .firstWhere((a) => a.id == 'ru-en');
  stdout.writeln('AFTER WRITING THE FOUR PROMPTS');
  stdout.writeln('  ${afterFiles.id} complete=${afterFiles.isComplete} '
      'still TODO: ${afterFiles.missing.length}');
  stdout.writeln('');

  // --- the next launch, with the pair stored in config ---
  final storedId = 'ru-en';
  final boot2 = PairRegistry.resolve(storedId);
  stdout.writeln('NEXT LAUNCH, config stores "$storedId"');
  stdout.writeln('  resolve() -> ${boot2.id} '
      'target=${boot2.target} native=${boot2.native} shipped=${boot2.shipped}');
  final ru = PackResolver(refs, pack: boot2);
  await ru.attach(levelSeed: null); // no seed: a discovered pack has no asset
  final ruMaster = await ru.prompt('master');
  final ruLevels = await ru.levels();
  stdout.writeln('  master.md    ${ruMaster.length} chars');
  stdout.writeln('  is the RUSSIAN text: ${ruMaster.startsWith('Ты — Котоба')}');
  stdout.writeln('  has the ja rule:   ${ruMaster.contains("NEVER add romaji")}');
  stdout.writeln('  correct.md   Russian: '
      '${(await ru.prompt('correct')).contains("Russian proofreader")}');
  stdout.writeln('  levels       ${ruLevels.map((l) => l.name).join(", ")}');
  stdout.writeln('');

  // --- and back again ---
  final back = PackResolver(refs, pack: PairRegistry.resolve(null));
  await back.attach(levelSeed: await _seed());
  stdout.writeln('SWITCHED BACK');
  stdout.writeln('  master.md is the Japanese one again: '
      '${(await back.prompt('master')).contains("NEVER add romaji")}');
  stdout.writeln('');

  // --- the failure this whole phase exists to prevent ---
  await registry.createCustom(target: 'de', native: 'en');
  await File('${refs}/de-en/master.md').writeAsString('Du bist...');
  final de = (await registry.discover()).firstWhere((a) => a.id == 'de-en');
  final deResolver = PackResolver(
    refs,
    pack: PairRegistry.resolve('de-en'),
    fallbackPack: LanguagePack.fallback,
  )..useSkeletonPredicate(PairRegistry.isSkeleton);
  await deResolver.attach(levelSeed: null);
  stdout.writeln('A PARTLY-WRITTEN PACK (master.md done, the rest stubs)');
  stdout.writeln('  picker shows: complete=${de.isComplete} '
      '(still TODO: ${de.missing.join(", ")}) — selectable, after confirming');
  stdout.writeln('  master.md  (written) -> "${await deResolver.prompt('master')}"');
  final deCorrect = await deResolver.prompt('correct');
  stdout.writeln('  correct.md (stub)    -> '
      '${deCorrect.isEmpty ? "EMPTY" : "the eng-jp text"} '
      '(${deCorrect.length} chars, ja proofreader: '
      '${deCorrect.contains("strict Japanese proofreader")})');
  stdout.writeln('  levels     (stub)    -> ${(await deResolver.levels()).length} levels '
      '(from the eng-jp folder)');
  stdout.writeln('  roles still falling back: '
      '${(await deResolver.fallingBackRoles()).join(", ")}');
  stdout.writeln('');
  stdout.writeln('  A stub is never sent to the model: it falls back to the shipped');
  stdout.writeln('  text, and every fallback is logged. The cost of that is a partly-');
  stdout.writeln('  German session following Japanese rules, which is why the picker');
  stdout.writeln('  names the unfinished files on the row and asks before switching.');
  stdout.writeln('');

  await root.delete(recursive: true);
}

Future<String?> _seed() async =>
    File('assets/levels.json').readAsString();
