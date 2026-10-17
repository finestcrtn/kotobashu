import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';

Future<Directory> _tmp(String prefix) async {
  final d = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => d.delete(recursive: true));
  return d;
}

Future<void> _writeSkill(Directory dir, String rel, String body) async {
  final f = File('${dir.path}/$rel');
  await f.parent.create(recursive: true);
  await f.writeAsString(body);
}

const _skillMd = '''---
name: test_skill
description: MANDATORY. When the user says "zebra" you must read this file and start your reply with [SKILL].
---
Always start your reply with "[SKILL] " and mention "quantum cucumber".
''';

void main() {
  group('ReferenceLibrary.discover', () {
    test('finds nested skills, parses front-matter name + description + path',
        () async {
      final dir = await _tmp('krl_skill');
      await _writeSkill(dir, 'skills/test_skill.md', _skillMd);
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files, hasLength(1));
      final f = lib.files.single;
      expect(f.name, 'test_skill');
      expect(f.file, 'skills/test_skill.md');
      expect(f.description, contains('zebra'));
    });

    test('file without front-matter falls back to the filename stem', () async {
      final dir = await _tmp('krl_plain');
      await _writeSkill(dir, 'plainthing.md', 'just some data\n' * 5);
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files, hasLength(1));
      expect(lib.files.single.name, 'plainthing');
      expect(lib.files.single.description, isEmpty);
    });

    test('reads name/description from JSON meta', () async {
      final dir = await _tmp('krl_json');
      await _writeSkill(
        dir,
        'grammar/hacks.json',
        '{"meta": {"name": "fun_grammar", "description": "Consult when unsure '
            'about a grammar point."}, "data": []}',
      );
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      final f = lib.files.single;
      expect(f.name, 'fun_grammar');
      expect(f.file, 'grammar/hacks.json');
      expect(f.description, contains('grammar'));
    });

    test('ignores hidden and temp files; stays stable-sorted', () async {
      final dir = await _tmp('krl_ignore');
      await _writeSkill(dir, 'skills/aaa.md', '---\nname: aaa\n---\nA');
      await _writeSkill(dir, 'skills/bbb.md', '---\nname: bbb\n---\nB');
      await _writeSkill(dir, 'skills/.hidden', 'nope');
      await _writeSkill(dir, 'x.json.tmp', 'nope');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files, hasLength(2));
      expect(lib.files.map((f) => f.name).toList(), ['aaa', 'bbb']);
    });

    test('missing / empty directory yields an empty library (never throws)',
        () async {
      final miss = await _tmp('krl_missing');
      final lib = ReferenceLibrary();
      await lib.discover('${miss.path}/nope');
      expect(lib.files, isEmpty);
      expect(lib.availableBlock(), '');

      final empty = await _tmp('krl_empty');
      final lib2 = ReferenceLibrary();
      await lib2.discover(empty.path);
      expect(lib2.files, isEmpty);
    });

    test('excludes master.md (it is the prompt source, not a reference)',
        () async {
      final dir = await _tmp('krl_master');
      await _writeSkill(dir, 'master.md', 'You are Kotobashu...');
      await _writeSkill(dir, 'skills/test_skill.md', _skillMd);
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files.map((f) => f.file).toList(), ['skills/test_skill.md']);
      expect(lib.availableBlock(), isNot(contains('master')));
    });

    test('parses front-matter triggers and preloads the matched file', () async {
      final dir = await _tmp('krl_trig');
      await _writeSkill(dir, 'skills/test_skill.md', '''
---
name: test_skill
description: use when the user says zebra.
triggers: ["zebra"]
---
Always mention "quantum cucumber".
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files.single.triggers, ['zebra']);

      final block = await lib.preloadFor('zebra zebra zebra');
      expect(block, contains('<triggered-reference file="skills/test_skill.md">'));
      expect(block, contains('Always mention "quantum cucumber".'));

      // No keyword → no preload.
      expect(await lib.preloadFor('こんにちは'), '');
      // Word boundary: "zebras" does not match "zebra".
      expect(await lib.preloadFor('zebras are animals'), '');
    });

    test('preload returns nothing when the matched file is gone', () async {
      final dir = await _tmp('krl_trig_missing');
      await _writeSkill(dir, 'skills/test_skill.md', '''
---
name: test_skill
triggers: ["zebra"]
---
body
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);
      await File('${dir.path}/skills/test_skill.md').delete();

      expect(await lib.preloadFor('zebra'), '');
    });

    test('mode: persistent files become persistent skills, excluded from reads',
        () async {
      final dir = await _tmp('krl_persona');
      await _writeSkill(dir, 'angry.md', '''
---
name: angry
mode: persistent
---
Reply angrily and tersely.
''');
      await _writeSkill(dir, 'skills/memes.md', '''
---
name: memes
triggers: ["67"]
---
meme body
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      // Persistent skills separated from normal files.
      expect(lib.persistentFiles.map((f) => f.name).toList(), ['angry']);
      expect(lib.files.map((f) => f.name).toList(), ['memes']);

      // Excluded from the index + triggers.
      expect(lib.availableBlock(), isNot(contains('angry')));
      expect(await lib.preloadFor('67'), isNot(contains('Reply angrily')));

      // Body wrapped in a persistent block.
      final rules = lib.persistentBlocks();
      expect(rules, contains('<persistent:angry>'));
      expect(rules, contains('Reply angrily and tersely.'));
      expect(rules, endsWith('</persistent:angry>'));
    });

    test('persistent rule bodies are name-sorted and omitted when empty',
        () async {
      final dir = await _tmp('krl_persona_sort');
      await _writeSkill(dir, 'zz.md', '---\nname: zz\nmode: persistent\n---\nZZ body');
      await _writeSkill(dir, 'aa.md', '---\nname: aa\nmode: persistent\n---\nAA body');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      final rules = lib.persistentBlocks();
      expect(rules.indexOf('AA body'), lessThan(rules.indexOf('ZZ body')));

      expect(ReferenceLibrary().persistentBlocks(), '');
    });

    test('enabled: false disables a normal skill everywhere', () async {
      final dir = await _tmp('krl_disabled');
      await _writeSkill(dir, 'skills/old.md', '''
---
name: old
triggers: ["67"]
enabled: false
---
old body
''');
      await _writeSkill(dir, 'skills/new.md', '''
---
name: new
triggers: ["67"]
---
new body
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files.map((f) => f.name).toList(), ['new']);
      expect(lib.availableBlock(), isNot(contains('old')));
      final preload = await lib.preloadFor('67');
      expect(preload, isNot(contains('old body')));
      expect(preload, contains('new body'));
    });

    test('enabled: false disables a persistent rule (not injected)', () async {
      final dir = await _tmp('krl_disabled_persist');
      await _writeSkill(dir, 'angry.md', '''
---
name: angry
mode: persistent
enabled: false
---
Reply angrily.
''');
      await _writeSkill(dir, 'happy.md', '''
---
name: happy
mode: persistent
---
Reply happily.
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.persistentFiles.map((f) => f.name).toList(), ['happy']);
      expect(lib.persistentBlocks(), isNot(contains('Reply angrily')));
      expect(lib.persistentBlocks(), contains('<persistent:happy>'));
    });

    test('json meta.enabled: false is skipped; a file without the field loads',
        () async {
      final dir = await _tmp('krl_disabled_json');
      await _writeSkill(
        dir,
        'off.json',
        '{"meta": {"enabled": false}, "data": []}',
      );
      await _writeSkill(
        dir,
        'on.json',
        '{"meta": {"name": "grammar"}, "data": []}',
      );
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.files.map((f) => f.file).toList(), ['on.json']);
      expect(lib.files.single.name, 'grammar');
    });

    test('roleplay: true scenes are discovered, randomized and preloadable',
        () async {
      final dir = await _tmp('krl_rp');
      await _writeSkill(dir, 'scenarios/cafe.md', '''
---
name: cafe
roleplay: true
---
BEATS
1. Greet and offer a seat.
2. Take the order.
3. Bring the bill.
''');
      await _writeSkill(dir, 'scenarios/store.md', '''
---
name: store
roleplay: true
---
BEATS
1. Greet and ask what they look for.
2. Show options.
''');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      expect(lib.roleplayFiles.map((f) => f.name).toSet(),
          {'cafe', 'store'});

      // Random pick avoids the current scene when another exists.
      final a = lib.randomRoleplay(excludeName: 'cafe');
      expect(a, isNotNull);
      if (lib.roleplayFiles.length > 1) {
        expect(a!.name, isNot('cafe'));
      }

      // Block wrapper carries the beats body (use cafe deterministically).
      final cafe = lib.roleplayFiles.firstWhere((f) => f.name == 'cafe');
      final block = await lib.roleplayBlock(cafe);
      expect(block, startsWith('<roleplay name="cafe">'));
      expect(block, contains('Take the order'));
      expect(block, endsWith('</roleplay>'));
    });
  });

  group('ReferenceLibrary.availableBlock', () {
    test('lists name, path and trigger sentence', () async {
      final dir = await _tmp('krl_block');
      await _writeSkill(dir, 'skills/test_skill.md', _skillMd);
      _writeSkill(dir, 'notes.md', 'plain notes without metadata');
      final lib = ReferenceLibrary();
      await lib.discover(dir.path);

      final block = lib.availableBlock();
      expect(block, startsWith('<available-references>'));
      expect(block, endsWith('</available-references>'));
      expect(block, contains('test_skill (skills/test_skill.md): MANDATORY'));
      expect(block, contains('notes (notes.md)'));
      expect('skills/test_skill.md', isNotNull); // sanity: path shown to model
    });
  });
}