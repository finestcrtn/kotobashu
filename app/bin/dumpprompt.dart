import 'dart:io';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/cefr.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/brain/prompts/modes.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
void main() async {
  final refs = Platform.environment['HOME']! + '/.local/share/com.kotoba.kotoba/references';
  final master = await File('$refs/master.md').readAsString();
  final roleplay = await File('$refs/modes/roleplay.md').readAsString();
  final profile = UserProfileFile('$refs/user.md');
  await profile.load();
  final p = BrainContext.build(
    userInfoMarkdown: profile.content,
    masterPromptOverride: master,
    modeBlock: '<mode:roleplay>\n$roleplay\n</mode:roleplay>',
    persistentRules: '',
    cefr: cefrBlockFor(1),
    stateBlock: 'Mode: roleplay\nScene: none',
    modeName: 'roleplay',
  );
  print('TOTAL: ${p.length} chars');
  print('=' * 60);
  print(p);
}
