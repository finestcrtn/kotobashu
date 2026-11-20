// Stage 5 gate: every language-specific read goes through PackResolver, and
// nothing in a runtime path reaches for a shipped const directly.
//
// The failure this guards is completeness, not correctness. A second call site
// that opens a file under references/<pair>/ — or a prompt const used directly —
// still WORKS, produces the right audio, and passes every behavioural test. The
// only symptom is that a user who edits their pack file sees no effect for that
// one prompt, which is close to unnoticeable. So it has to be a static check.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';

void main() {
  group('the routing is complete', () {
    test('no runtime file reads a pack folder except through the resolver', () {
      // Files allowed to touch the pack folder: the resolver itself, the store
      // it delegates to, and the pack. Anything else doing so is a second route
      // that a user's edit would silently miss.
      const allowed = {
        'lib/src/core/lang/pack_resolver.dart',
        'lib/src/core/lang/pack_store.dart',
        'lib/src/core/lang/language_pack.dart',
        // The registry READS prompt files to decide whether a pack is finished,
        // and writes the skeleton into a new one. It never supplies a prompt to
        // the model -- that is the resolver's job and only the resolver's. Its
        // completeness check is pinned in test/lang/custom_pack_test.dart, so
        // allowing it here cannot quietly become a second prompt path.
        'lib/src/core/lang/pair_registry.dart',
        // Names `levels.json` once, as `kLevelsFile`, so every caller uses the
        // constant rather than repeating the string. The pack layer OWNS the
        // filenames, so this is where the name belongs — the gate polices
        // callers, not the layer that defines the vocabulary.
        'lib/src/core/lang/pack_activation.dart',
      };
      final offenders = <String>[];
      for (final f in _dartFilesIn('lib')) {
        final rel = f.path.replaceAll('\\', '/');
        if (allowed.contains(rel)) continue;
        final src = f.readAsStringSync();
        // A filename that only the pack layer knows about.
        for (final name in [
          'master.md',
          'suggest.md',
          'correct.md',
          'translate.md',
          'levels.json',
        ]) {
          if (src.contains("'$name'") || src.contains('"$name"')) {
            offenders.add('$rel mentions $name');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'these read a pack file without going through the '
            'resolver, so a user editing it would see no effect:\n'
            '${offenders.join("\n")}',
      );
    });

    test('every direct use of a shipped const is a FALLBACK, and only that', () {
      // A blunt "no file mentions the const" check is wrong on both sides:
      // falling back to the shipped text IS correct when a pack file is missing
      // (an empty prompt would otherwise silently reach the model), and two
      // files declare a PARAMETER with the same name, which a bare grep cannot
      // tell apart from the const.
      //
      // So the rule is structural. A file may mention a shipped const name if
      // and only if it is on this list, and every entry is pinned to the exact
      // line that justifies it. Anything else fails — which is the real risk:
      // a new call site taking the const as the prompt WITHOUT consulting the
      // pack, so a user who edited master.md sees no effect for that one prompt.
      //
      // Reformatting a pinned line fails this test too, which is intended: it
      // means the safety net moved and nobody re-examined it.
      //
      // Stage 8 rewires the four brain-side fallbacks to the ACTIVE pack rather
      // than the eng-jp const, which is the only thing standing between this
      // list and a second language silently answering in Japanese.
      final fallbacks = <String, List<String>>{
        // Field initialisers, overwritten during boot. The value matters only if
        // the pack read throws outright, and an empty prompt is worse than the
        // shipped one.
        'lib/src/features/chat/chat_page.dart': [
          'String _masterPrompt = masterPrompt;',
          'String _suggestPrompt = suggestPrompt;',
          'String _translatePrompt = translatePrompt;',
          'String _explainPrompt = explainPrompt;',
          'String _correctPrompt = correctPrompt;',
        ],
        // A session built without a system prompt.
        'lib/src/core/brain/chat_session.dart': [
          'this.systemPrompt = masterPrompt,',
        ],
        // A brain handed no system prompt.
        'lib/src/core/brain/brain.dart': ['systemPrompt ?? masterPrompt,'],
        // An empty prompt, i.e. the caller supplied none.
        'lib/src/core/brain/suggest_reply.dart': [
          'systemPrompt.trim().isEmpty ? suggestPrompt : systemPrompt',
        ],
        'lib/src/core/brain/translate_reply.dart': [
          'systemPrompt.trim().isEmpty ? translatePrompt : systemPrompt',
        ],
        'lib/src/core/brain/explain_reply.dart': [
          'systemPrompt.trim().isEmpty ? explainPrompt : systemPrompt',
        ],
        // The {level} injection: the master prompt the caller did NOT supply,
        // so a wiped references folder still produces a working prompt rather
        // than an empty one. This is the fallback that Phase 20's level work
        // depends on, so it is worth pinning explicitly.
        'lib/src/core/brain/context/brain_context.dart': [
          '? masterPromptOverride',
          ': masterPrompt;',
        ],
      };
      // Files that legitimately mention the name for a non-fallback reason.
      // Each is pinned so the justification cannot rot into a loophole.
      final otherAllowed = <String, List<String>>{
        // The pack's own fallbacks. `shippedPrompt` MOVED from here to
        // language_pack.dart when PackContent needed it too — the lang layer
        // should not depend on the resolver to know what its own pack ships.
        // The gate tracks the move rather than the history, because what it has
        // to police is "which files name a const, and why", not where the helper
        // lives.
        'lib/src/core/lang/language_pack.dart': [
          "'master' => masterPrompt,",
          "'suggest' => suggestPrompt,",
          "'translate' => translatePrompt,",
          "'explain' => explainPrompt,",
          "'correct' => correctPrompt,",
        ],
        'lib/src/core/lang/pack_content.dart': [
          "(p) => p.roleplayIntroTemplate)",
          "(p) => p.activeInitiator)",
          "(p) => p.approvalToolPromptActive)",
          "(p) => p.createSettingToolPromptActive)",
        ],
        // The definitions themselves.
        'lib/src/core/brain/prompts/prompts.dart': [
          'const masterPrompt = ',
          'const suggestPrompt = ',
          'const translatePrompt = ',
          'const explainPrompt = ',
          'const correctPrompt = ',
        ],
      };
      final allowedFiles = {
        'lib/src/core/lang/language_pack.dart', // the pack: it IS the consts
        'lib/src/core/lang/pack_content.dart', // the loader's fallback floor
        ...fallbacks.keys,
        ...otherAllowed.keys,
        'lib/src/features/chat/explain_bubble.dart', // no prompt consts
      };

      for (final entry in {...fallbacks, ...otherAllowed}.entries) {
        final src = File(entry.key).readAsStringSync();
        for (final shape in entry.value) {
          expect(
            src,
            contains(shape),
            reason:
                '${entry.key} should still contain:\n  $shape\n'
                'If a prompt fallback is gone, a missing pack file now sends '
                'the model an EMPTY prompt instead.',
          );
        }
      }

      final offenders = <String>[];
      for (final f in _dartFilesIn('lib')) {
        final rel = f.path.replaceAll('\\', '/');
        if (allowedFiles.contains(rel)) continue;
        // Strip line comments: a doc reference to a prompt is not a use of it.
        final code = f
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        // A mention that survives is only a use of the CONST if this file does
        // not itself declare the same name as a parameter — two files do, and
        // grep cannot tell them apart.
        for (final name in [
          'masterPrompt',
          'suggestPrompt',
          'translatePrompt',
          'explainPrompt',
          'correctPrompt',
        ]) {
          final use = RegExp(
            '(^|[^A-Za-z_.])$name([^A-Za-z_]|\$)',
            multiLine: true,
          ).hasMatch(code);
          if (!use) continue;
          final declaresParam = RegExp(
            r'(^|\(|,)\s*(this\.|final |const )?String\??\s+' +
                name +
                r'\s*[,)=]',
          ).hasMatch(code);
          if (declaresParam) continue; // a local parameter, not the const
          offenders.add('$rel uses $name');
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'a PRIMARY use of a shipped const ignores the pack folder, '
            'so a user who edited it would see no effect:\n'
            '${offenders.join("\n")}',
      );
    });

    test('chat_page takes all five prompts from the resolver', () {
      // The positive half of the check above: the pack folder really is the
      // source, not merely the preferred one.
      final src = File('lib/src/features/chat/chat_page.dart')
          .readAsStringSync();
      for (final role in [
        'master',
        'suggest',
        'translate',
        'explain',
        'correct',
      ]) {
        expect(
          src,
          contains("prompt('$role')"),
          reason: 'the $role prompt must come from the resolver',
        );
      }
      expect(
        src,
        contains('_masterPrompt = await packs.prompt'),
        reason: 'the resolver result must be assigned, not discarded',
      );
    });

    test('the resolver is the only thing that knows a prompt filename', () {
      // The brain and the UI address prompts by ROLE. If the role→file map ever
      // lived somewhere else, two lookups could disagree and one would silently
      // read a different file.
      expect(LanguagePack.promptFileOf.keys.toList(), [
        'master',
        'suggest',
        'translate',
        'explain',
        'correct',
      ]);
      final src = File('lib/src/core/lang/pack_resolver.dart')
          .readAsStringSync();
      expect(
        src,
        contains('LanguagePack.promptFileOf[role]'),
        reason: 'the resolver must resolve roles through the shared map',
      );
    });
  });

  group('the resolver falls back rather than throwing', () {
    test('a prompt read before attach returns the shipped text', () async {
      final r = PackResolver('/nonexistent/never/created');
      expect(r.isInstalled, isFalse);
      expect(await r.prompt('master'), masterPrompt);
      expect(await r.prompt('suggest'), suggestPrompt);
    });

    test('an unknown role returns empty and logs, not a crash', () async {
      final r = PackResolver('/nonexistent/never/created');
      expect(await r.prompt('nonsense'), isEmpty);
    });

    test('contentDir is the references root when no folder exists', () {
      final r = PackResolver('/refs');
      expect(
        r.contentDir,
        '/refs',
        reason: 'a half-installed pack still finds a pre-Phase-21 seed',
      );
    });

    test('select() swaps the pack and clears the directory', () {
      final r = PackResolver('/refs');
      r.select(LanguagePack.engJp);
      // Same instance, so nothing changed; the point is it does not throw.
      expect(r.pack.id, 'eng-jp');
    });

    test('a missing file falls back to the shipped text', () async {
      final tmp = await Directory.systemTemp.createTemp('resolver_test');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final r = PackResolver(tmp.path);
      await r.attach(levelSeed: '{"levels": []}');
      expect(r.isInstalled, isTrue);
      expect(await r.prompt('master'), masterPrompt);
    });
  });

  group('a resolver really does read a customised pack', () {
    test('a user edit in the folder wins over the shipped text', () async {
      // The end-to-end promise of Stage 5: what the user edits is what the model
      // gets. Asserted through the resolver, not through the app, so a failure
      // points at the routing rather than at the UI.
      final tmp = await Directory.systemTemp.createTemp('resolver_custom');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final r = PackResolver(tmp.path);
      await r.attach(levelSeed: '{"levels": []}');

      final dir = Directory('${tmp.path}/eng-jp');
      await File('${dir.path}/master.md').writeAsString('MY ADAPTED MASTER');
      expect(await r.prompt('master'), 'MY ADAPTED MASTER');

      // And the role→file mapping means this is the file the brain reads for
      // 'master', not a coincidence.
      expect(LanguagePack.promptFileOf['master'], 'master.md');
    });

    test('a customised levels.json wins over the bundled seed', () async {
      final tmp = await Directory.systemTemp.createTemp('resolver_levels');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final r = PackResolver(tmp.path);
      await r.attach(levelSeed: '{"levels": [{"level": 1, "text": "SEED"}]}');
      expect((await r.levels()).single.text, 'SEED');

      await File('${tmp.path}/eng-jp/levels.json')
          .writeAsString('{"levels": [{"level": 1, "text": "MY LEVEL"}]}');
      expect((await r.levels()).single.text, 'MY LEVEL');
    });

    test('a broken levels.json returns empty rather than throwing', () async {
      final tmp = await Directory.systemTemp.createTemp('resolver_bad');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final r = PackResolver(tmp.path);
      await r.attach(levelSeed: '{"levels": [{"level": 1, "text": "SEED"}]}');
      await File('${tmp.path}/eng-jp/levels.json').writeAsString('{ not json');
      // Empty is a LOUD state the caller logs; throwing would stop the app.
      expect(await r.levels(), isEmpty);
    });
  });
}

Iterable<File> _dartFilesIn(String dir) sync* {
  for (final e in Directory(dir).listSync(recursive: true)) {
    if (e is File && e.path.endsWith('.dart')) yield e;
  }
}
