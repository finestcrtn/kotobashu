import 'dart:io';

import '../../debug/debug_log.dart';
import 'brain_tool.dart';

/// Reads a reference file (grammar tables, word lists, phrase sheets) from the
/// app's read-only references directory.
///
/// This is the "give me this file" mechanism: the model asks for a file by
/// name, the app hands over its contents (bounded) as the tool result, and the
/// model factors it into its reply. Informational tool: `waitForResult` is
/// true, so the turn loops back once with the file in context.
class ReadReferenceTool extends BrainTool {
  ReadReferenceTool(this.referencesDir);

  /// Absolute path of the allowlisted directory reference files live in.
  final String referencesDir;

  /// Raw bytes upper bound handed back to the model per read. Keeps a huge
  /// file from bloating a small local context window.
  static const int maxResultChars = 2000;

  @override
  String get name => 'read_reference';

  @override
  String get description =>
      'Read a reference or skill file from the app. If a trigger keyword of a '
      'file in <available-references> matched the user\'s message, that file is '
      'already provided to you as a <triggered-reference> — use it directly, '
      'do not re-read it. Otherwise, read the file before answering with it '
      'when you are unsure about a grammar point, a word, or a set phrase.';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'file': {
            'type': 'string',
            'description': 'File name of the reference (e.g. '
                '"grammar.json", "particles.md").',
          },
        },
        'required': ['file'],
        'additionalProperties': false,
      };

  @override
  bool get waitForResult => true;

  @override
  Future<BrainToolResult> execute(Map<String, dynamic> arguments) async {
    final input = arguments['file'];
    if (input is! String || input.trim().isEmpty) {
      return const BrainToolResult(modelReply: 'Error: a "file" is required.');
    }
    final file = input.replaceAll('\\', '/');

    // Allow subpaths (skills/*.md) but never escape the references directory:
    // reject absolute paths and any `..` segment (no realpath needed).
    final segments = file.split('/');
    if (file.startsWith('/') ||
        segments.contains('..') ||
        segments.any((s) => s.isEmpty)) {
      return const BrainToolResult(
        modelReply: 'Error: the path must stay inside references/.',
      );
    }

    final f = File('$referencesDir/$file');
    if (!await f.exists()) {
      return BrainToolResult(modelReply: 'Error: reference "$file" not found.');
    }

    late final String content;
    try {
      content = await f.readAsString();
    } catch (e) {
      return BrainToolResult(
        modelReply: 'Error: could not read "$file": $e',
      );
    }
    if (content.isEmpty) {
      DebugLog.log('TOOL-READ', '«$file» empty');
      return BrainToolResult(modelReply: 'File "$file" is empty.');
    }

    final truncated = content.length > maxResultChars;
    final bounded = truncated
        ? '${content.substring(0, maxResultChars)}\n…(truncated)'
        : content;
    DebugLog.log(
      'TOOL-READ',
      '«$file» bytes=${content.length} truncated=$truncated',
    );
    return BrainToolResult(
      modelReply: '<file:$file>\n$bounded\n</file:$file>',
    );
  }
}