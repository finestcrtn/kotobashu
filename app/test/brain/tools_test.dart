import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/brain/tools/read_reference.dart';
import 'package:kotoba/src/core/brain/tools/update_learning_progress.dart';

Future<Directory> _tmpDir(String prefix) async {
  final d = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => d.delete(recursive: true));
  return d;
}

/// Creates `references/user.md` in [dir] and returns a loaded profile.
Future<UserProfileFile> _profile(Directory dir) async {
  final refs = Directory('${dir.path}/references');
  await refs.create(recursive: true);
  final f = File('${refs.path}/user.md');
  if (!await f.exists()) {
    await f.writeAsString(UserProfileFile.defaultTemplate);
  }
  final profile = UserProfileFile(f.path);
  await profile.load();
  return profile;
}

void main() {
  group('ReadReferenceTool', () {
    test('reads a flat allowlisted file, bounded to maxResultChars', () async {
      final dir = await _tmpDir('kotoba-read-ref');
      final file = File('${dir.path}/particles.md');
      final big = 'x' * (ReadReferenceTool.maxResultChars + 500);
      await file.writeAsString(big);

      final tool = ReadReferenceTool(dir.path);
      final out = await tool.execute({'file': 'particles.md'});

      expect(out.modelReply, startsWith('<file:particles.md>'));
      expect(out.modelReply, contains('(truncated)'));
      expect(out.modelReply.length,
          lessThan(ReadReferenceTool.maxResultChars + 100));
    });

    test('rejects paths that escape the references directory', () async {
      final dir = await _tmpDir('kotoba-read-ref');
      final tool = ReadReferenceTool(dir.path);

      expect(
        (await tool.execute({'file': '../secret'})).modelReply,
        contains('inside references'),
      );
      expect(
        (await tool.execute({'file': '/etc/passwd'})).modelReply,
        contains('inside references'),
      );
    });

    test('allows safe relative subpaths (skills/*.md)', () async {
      final dir = await _tmpDir('kotoba-read-ref');
      await Directory('${dir.path}/skills').create();
      await File('${dir.path}/skills/test_skill.md').writeAsString(
        '# skill\nAlways reply [SKILL] character.',
      );

      final tool = ReadReferenceTool(dir.path);
      final out = await tool.execute({'file': 'skills/test_skill.md'});

      expect(out.modelReply, startsWith('<file:skills/test_skill.md>'));
      expect(out.modelReply, contains('Always reply [SKILL] character.'));
    });

    test('reports a missing file', () async {
      final dir = await _tmpDir('kotoba-read-ref');
      final tool = ReadReferenceTool(dir.path);

      final out = await tool.execute({'file': 'nope.json'});
      expect(out.modelReply, contains('not found'));
    });

    test('is informational (waitForResult true)', () {
      final dir = Directory.systemTemp.createTempSync('kotoba-read-ref');
      addTearDown(() => dir.delete(recursive: true));
      expect(ReadReferenceTool(dir.path).waitForResult, isTrue);
    });
  });

  group('UpdateLearningProgressTool', () {
    int count(String hay, String needle) => needle.allMatches(hay).length;

    test('appends progress bullets under the auto section', () async {
      final dir = await _tmpDir('kotoba-mem');
      final profile = await _profile(dir);
      final tool = UpdateLearningProgressTool(profile);

      final out = await tool.execute({
        'topics': ['ordering food'],
        'mistakes': ['の vs を'],
        'learned': ['katakana'],
      });

      expect(out.modelReply, 'Saved to learning memory.');
      expect(profile.content, contains('- topics: ordering food'));
      expect(profile.content, contains('- mistakes: の vs を'));
      expect(profile.content, contains('- learned: katakana'));
      expect(profile.content, contains(UserProfileFile.autoHeader));
    });

    test('dedupes repeated entries', () async {
      final dir = await _tmpDir('kotoba-mem');
      final profile = await _profile(dir);
      final tool = UpdateLearningProgressTool(profile);

      await tool.execute({'topics': ['verbs']});
      await tool.execute({'topics': ['verbs', 'adjectives']});

      expect(count(profile.content, '- topics: verbs'), 1);
      expect(count(profile.content, '- topics: adjectives'), 1);
    });

    test('empty progress does not touch the file', () async {
      final dir = await _tmpDir('kotoba-mem');
      final profile = await _profile(dir);
      final before = profile.content;
      final tool = UpdateLearningProgressTool(profile);

      final out = await tool.execute(<String, Object>{});
      expect(out.modelReply, contains('Nothing to save'));
      expect(profile.content, before);
    });

    test('is a side-effect (waitForResult false)', () {
      final dir = Directory.systemTemp.createTempSync('kotoba-mem');
      addTearDown(() => dir.delete(recursive: true));
      expect(
        UpdateLearningProgressTool(
          UserProfileFile('${dir.path}/references/user.md'),
        ).waitForResult,
        isFalse,
      );
    });

    test('writes explicitly-stated profile facts to user.md', () async {
      final dir = await _tmpDir('kotoba-mem');
      final profile = await _profile(dir);
      final tool = UpdateLearningProgressTool(profile);

      final out = await tool.execute({
        'user': {
          'level': 3,
          'politeness': 'casual',
          'nativeLanguage': 'Spanish',
          'goals': ['pass N3'],
          'interests': ['anime', 'gaming'],
          'knownTopics': ['katakana'],
        },
      });

      expect(out.modelReply, 'Saved to learning memory.');
      expect(profile.content, contains('- level: 3'));
      expect(profile.content, contains('- politeness: casual'));
      expect(profile.content, contains('- nativeLanguage: Spanish'));
      expect(profile.content, contains('- goals: pass N3'));
      expect(profile.content, contains('- interests: anime, gaming'));
      expect(profile.content, contains('- knownTopics: katakana'));

      // Persisted on disk too.
      final onDisk =
          await File('${dir.path}/references/user.md').readAsString();
      expect(onDisk, contains('- level: 3'));
    });

    test('drops invalid level/politeness from a profile write', () async {
      final dir = await _tmpDir('kotoba-mem');
      final profile = await _profile(dir);
      final tool = UpdateLearningProgressTool(profile);

      await tool.execute({
        'user': {
          'level': 99,
          'politeness': 'aggressive',
          'goals': ['travel'],
        },
      });

      expect(profile.content, contains('- goals: travel'));
      expect(profile.content, isNot(contains('- level: 99')));
      expect(profile.content, isNot(contains('- politeness: aggressive')));
      // Defaults in the user-owned part are untouched.
      expect(profile.content, contains('- Level: 1'));
    });
  });
}