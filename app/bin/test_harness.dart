import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/cefr.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/brain/prompts/modes.dart';
import 'package:kotoba/src/core/debug/debug_log.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Headless CLI test harness — same code path as the GUI app.
///
/// Usage:
///   dart run test_harness.dart [--mode free|roleplay|learn] [--level 0|1|2|3]
Future<void> main(List<String> args) async {
  var mode = ChatMode.free;
  var level = 1;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--mode' && i + 1 < args.length) {
      mode = ChatMode.fromWire(args[i + 1]) ?? ChatMode.free;
      i++;
    }
    if (args[i] == '--level' && i + 1 < args.length) {
      level = int.tryParse(args[i + 1]) ?? 1;
      i++;
    }
  }

  final localLlm = LocalLlmService();
  final devModel =
      '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';
  DebugLog.useStderr = true;
  stderr.writeln('Starting llama-server with $devModel ...');
  final baseUrl = await localLlm.start(
    modelPath: devModel, gpuLayers: 99, contextSize: 4096, threads: 10,
  );
  stderr.writeln('Server ready at $baseUrl');

  final support = Directory('/home/finestcrtn/.local/share/com.kotoba.kotoba');
  final refsDir = '${support.path}/references';
  final dir = Directory(refsDir);
  if (!await dir.exists()) await dir.create(recursive: true);

  final masterFile = File('$refsDir/master.md');
  if (!await masterFile.exists()) {
    await masterFile.writeAsString(masterPrompt);
  }

  final referenceLibrary = ReferenceLibrary();
  await referenceLibrary.discover(refsDir);

  final profile = UserProfileFile('$refsDir/user.md');
  await profile.load();

  final brain = Brain(
    systemPrompt: BrainContext.build(
      userInfoMarkdown: profile.content,
      
      
      
    ),
  );

  brain.client.baseUrl = baseUrl;
  brain.client.model = 'local';
  brain.client.streaming = false;

  stderr.writeln('Mode: ${mode.wire}, Level: $level');
  stderr.writeln('Ready. Type a message (empty line to quit).');

  String? activeScene;

  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final text = line.trim();
    if (text.isEmpty) break;

    if (text.startsWith('/scene ')) {
      final sceneName = text.substring(7).trim();
      final scene = referenceLibrary.roleplayFiles
          .where((f) => f.name == sceneName).firstOrNull;
      if (scene != null) {
        activeScene = scene.name;
        final sceneBody = scene.body.trim();
        brain.setSystemPrompt(BrainContext.build(
          userInfoMarkdown: profile.content,
          
          
          
          
          
        ));
        // Send the scene command to get the opening line
        final turn = await brain.send(text);
        stdout.writeln(jsonEncode({
          'reply': turn.speakText,
          'has_correction': turn.hasCorrection,
          'suggested_replies': turn.suggestedReplies,
        }));
        stdout.flush();
        stderr.writeln('Scene: $activeScene');
        continue;
      } else {
        stderr.writeln('Unknown scene. Available: ${referenceLibrary.roleplayFiles.map((f) => f.name).join(', ')}');
        continue;
      }
    }
    if (text.startsWith('/mode ')) {
      final newMode = ChatMode.fromWire(text.substring(6).trim());
      if (newMode != null) {
        mode = newMode;
        // Get scene body if still in roleplay
        String? sceneBody;
        if (mode == ChatMode.roleplay && activeScene != null) {
          final scene = referenceLibrary.roleplayFiles
              .where((f) => f.name == activeScene).firstOrNull;
          sceneBody = scene?.body.trim();
        }
        brain.setSystemPrompt(BrainContext.build(
          userInfoMarkdown: profile.content,
          
          
          
          
          
        ));
        stderr.writeln('Mode: ${mode.wire}');
        continue;
      }
    }
    if (text.startsWith('/level ')) {
      level = int.tryParse(text.substring(7).trim()) ?? level;
      String? sceneBody;
      if (mode == ChatMode.roleplay && activeScene != null) {
        final scene = referenceLibrary.roleplayFiles
            .where((f) => f.name == activeScene).firstOrNull;
        sceneBody = scene?.body.trim();
      }
      brain.setSystemPrompt(BrainContext.build(
        userInfoMarkdown: profile.content,
        
        
        
        
        
      ));
      stderr.writeln('Level: $level');
      continue;
    }
    if (text == '/reset') {
      brain.reset();
      stderr.writeln('Reset');
      continue;
    }

    try {
      final turn = await brain.send(text);
      stdout.writeln(jsonEncode({
        'reply': turn.speakText,
        'has_correction': turn.hasCorrection,
        'suggested_replies': turn.suggestedReplies,
      }));
      stdout.flush();
    } catch (e) {
      stdout.writeln(jsonEncode({'error': e.toString()}));
      stdout.flush();
    }
  }

  await localLlm.stop();
  stderr.writeln('Done.');
}

String _modeBlockFor(ChatMode mode) {
  switch (mode) {
    case ChatMode.free:
      return modeFreeBlock;
    case ChatMode.roleplay:
      return modeRoleplayBlock;
    case ChatMode.learn:
      return modeLearnBlock;
  }
}
