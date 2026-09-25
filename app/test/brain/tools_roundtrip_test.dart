import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/brain/tools/read_reference.dart';
import 'package:kotoba/src/core/brain/tools/update_learning_progress.dart';

Future<Directory> _tmpDir(String prefix) async {
  final d = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => d.delete(recursive: true));
  return d;
}

/// A distinctive, sanitize-safe code phrase that cannot appear by accident.
const _codePhrase = 'KOTOBA-WRITE-READ-2F9Z';

/// Scripted client: returns each step in [steps] in order (last one repeats).
class _ScriptedClient extends LlmClient {
  _ScriptedClient() : super(baseUrl: 'http://fake');
  final List<List<Map<String, dynamic>>> calls = [];
  List<ChatStep> steps = [];
  int _i = 0;

  @override
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    calls.add(messages);
    final idx = _i.clamp(0, steps.length - 1);
    _i++;
    final step = steps[idx];
    // Re-deliver as two text deltas so the live onSpeak path is exercised.
    if (step.text.isNotEmpty && onText != null) {
      final half = step.text.length ~/ 2;
      onText(step.text.substring(0, half));
      onText(step.text.substring(half));
    }
    return step;
  }
}

void main() {
  group('write + read tool round trip (code phrase on disk)', () {
    test('write: update_learning_progress persists the code phrase to '
        'user.md on disk', () async {
      final root = await _tmpDir('krr_w');
      final refs = Directory('${root.path}/references');
      await refs.create(recursive: true);
      final profile = UserProfileFile('${refs.path}/user.md');
      await profile.load();

      final tool = UpdateLearningProgressTool(profile);
      final out = await tool.execute({'notes': [_codePhrase]});

      expect(out.modelReply, contains('Saved'));

      // In-memory view saw it.
      expect(profile.content, contains('- notes: $_codePhrase'));

      // Ground truth: the actual file on disk contains the phrase.
      final onDisk = await File('${refs.path}/user.md').readAsString();
      expect(onDisk, contains(_codePhrase));
    });

    test('read: read_reference reports exactly what is in its file', () async {
      final root = await _tmpDir('krr_r');
      final refs = Directory('${root.path}/references');
      await refs.create(recursive: true);
      final file = File('${refs.path}/phrases.md');
      await file.writeAsString('## check\n$_codePhrase\n');

      final tool = ReadReferenceTool(refs.path);
      final out = await tool.execute({'file': 'phrases.md'});

      // The tool must say what is actually in the file: its whole content.
      final groundTruth = await file.readAsString();
      expect(out.modelReply, contains(groundTruth.trim()));
      // And the code phrase itself must be present verbatim.
      expect(out.modelReply, contains(_codePhrase));
    });

    test('Brain loop: model writes the phrase, then reads back the same file',
        () async {
      final root = await _tmpDir('krr_loop');

      // The reference file the read half will ask for, pre-seeded with the
      // same code phrase so "written then read back" is one story. The user
      // profile file lives in the same references/ dir.
      final refs = Directory('${root.path}/references');
      await refs.create(recursive: true);
      await File('${refs.path}/check.json').writeAsString(
        jsonEncode({'code': _codePhrase}),
      );
      final profile = UserProfileFile('${refs.path}/user.md');
      await profile.load();

      final brain = Brain(
        client: _ScriptedClient()
          ..steps = [
            // Turn 1: side-effect write (reply text + tool call together).
            ChatStep(text: 'Saved.', toolCalls: [
              ChatToolCall(
                id: 'w1',
                name: 'update_learning_progress',
                arguments: '{"notes":["$_codePhrase"]}',
              ),
            ]),
            // Turn 2a: informational read (no text -> must loop).
            ChatStep(text: '', toolCalls: [
              ChatToolCall(
                id: 'r1',
                name: 'read_reference',
                arguments: '{"file":"check.json"}',
              ),
            ]),
            // Turn 2b: final reply echoes the code phrase read from the file.
            ChatStep(text: _codePhrase, toolCalls: []),
          ],
        tools: [
          ReadReferenceTool(refs.path),
          UpdateLearningProgressTool(profile),
        ],
      );

      // Turn 1: the write side, executed inside the loop.
      final wrote = await brain.send('remember this phrase');
      expect(wrote.speakText, 'Saved.');
      // The side-effect tool really wrote the phrase to its file.
      final brainOnDisk = await File('${refs.path}/user.md').readAsString();
      expect(brainOnDisk, contains(_codePhrase));

      // Turn 2: the read side.
      final client = brain.client as _ScriptedClient;
      final read = await brain.send('what does the file say?');
      expect(read.speakText, _codePhrase);

      // The read tool's output (real file content) was fed back to the model:
      // the continuation request contains a role:tool message with the phrase.
      final toolMsg = client.calls[2]
          .where((m) => m['role'] == 'tool' && m['content'] is String)
          .cast<Map<String, dynamic>>()
          .map((m) => m['content']! as String);
      expect(toolMsg.any((c) => c.contains(_codePhrase)), isTrue);
    });
  });
}