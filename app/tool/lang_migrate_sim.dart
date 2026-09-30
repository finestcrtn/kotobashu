// Runs the real boot-time migration + seeding against a COPY of the live
// references directory, and proves nothing the user had is lost.
//
// This is deliberately NOT a unit test with invented fixtures. The thing that
// has to be right is what happens to files that already exist on a real
// machine, and a fixture written to match the code proves nothing. The input is
// the actual `~/.local/share/com.kotoba.kotoba/references` as it stands today.
//
//   dart run tool/lang_migrate_sim.dart --refs /tmp/refs-sim
//
// Prints before/after hashes for every file. Run it against a copy, never the
// live directory: the first thing it does is MOVE files.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';

Future<String?> _hashOf(File f) async {
  if (!await f.exists()) return null;
  return PackMeta.hashOf(await f.readAsString());
}

Future<void> main(List<String> argv) async {
  var refs = '/tmp/refs-sim';
  for (var i = 0; i < argv.length; i++) {
    if (argv[i] == '--refs' && i + 1 < argv.length) refs = argv[i + 1];
  }
  stdout.writeln('references dir: $refs');
  stdout.writeln('');

  final pack = LanguagePack.engJp;
  final watch = [
    'master.md',
    'suggest.md',
    'translate.md',
    'correct.md',
    'topics.jsonl',
    'scenarios.jsonl',
  ];

  stdout.writeln('BEFORE');
  final before = <String, String?>{};
  for (final n in watch) {
    before[n] = await _hashOf(File(p.join(refs, n)));
    stdout.writeln('  ${n.padRight(18)} ${before[n] ?? "(absent)"}');
  }
  stdout.writeln('');

  stdout.writeln('MIGRATE');
  final moved = await migrateLegacyFiles(
    refsDir: refs,
    packId: pack.id,
    files: LanguagePack.fileOrder,
  );
  stdout.writeln('  moved: ${moved.isEmpty ? "(none)" : moved.join(", ")}');
  stdout.writeln('');

  stdout.writeln('SEED');
  final store = PackStore(refs);
  final levelSeed = File('assets/levels.json').readAsStringSync();
  final results = await store.ensure(pack, levelSeed: levelSeed);
  for (final r in results) {
    stdout.writeln('  ${r.outcome.name.padRight(15)} ${r.file}'
        '${r.detail.isEmpty ? '' : '  (${r.detail})'}');
  }
  stdout.writeln('');

  stdout.writeln('AFTER — the pre-existing files must be byte-identical');
  var lost = 0;
  for (final n in watch) {
    final after = await _hashOf(File(p.join(refs, pack.id, n)));
    final same = after == before[n];
    if (!same) lost++;
    stdout.writeln('  ${n.padRight(18)} ${after ?? "(absent)"}'
        '   ${before[n] == null ? "(was absent, now seeded)" : (same ? "UNCHANGED" : "*** CHANGED ***")}');
  }
  stdout.writeln('');
  stdout.writeln('  old top-level leftovers: '
      '${(await Future.wait(watch.map((n) => File(p.join(refs, n)).exists())))
          .where((e) => e).length} (want 0)');
  stdout.writeln('  vestigial empty subdirs left: '
      '${(await Future.wait(['curriculum','modes','scenarios','skills'].map((d) async => Directory(p.join(refs,d)).exists()))).where((e)=>e).length}');
  stdout.writeln('');

  stdout.writeln('SECOND BOOT (must be a no-op)');
  final again = await store.ensure(pack, levelSeed: levelSeed);
  final notUnchanged =
      again.where((r) => r.outcome != SyncOutcome.unchanged).toList();
  stdout.writeln('  files touched: ${notUnchanged.length} (want 0)');
  for (final r in notUnchanged) {
    stdout.writeln('    ${r.outcome.name} ${r.file}');
  }
  stdout.writeln('');

  stdout.writeln('meta.json');
  final meta = File(p.join(refs, pack.id, PackMeta.metaFileName));
  if (await meta.exists()) {
    final m = jsonDecode(await meta.readAsString()) as Map;
    for (final e in m.entries) {
      final v = e.value as Map;
      stdout.writeln('  ${(e.key as String).padRight(18)} '
          'shipped=${v['shipped']} current=${v['current']}'
          '${v['shipped'] == v['current'] ? "" : "   (user-owned)"}');
    }
  }
  stdout.writeln('');
  stdout.writeln(lost == 0
      ? 'OK: every pre-existing file survived the migration unchanged.'
      : '*** $lost FILES CHANGED ***');
  stdout.writeln('A user-edit demonstration: modify eng-jp/master.md, run again,');
  stdout.writeln('and the second-boot line above must stay 0 files touched.');
}
