import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Always-on debug logging for the whole app: STT → LLM → tools → TTS and the
/// background work (memory writes, compaction, session lifecycle).
///
/// Every captured event is printed to stdout (with a `[KOTOBADBG …]` prefix)
/// and mirrored to `/tmp/kotoba-debug/console.log` so it can be watched live
/// with `tail -f` even without a visible terminal. Text payloads are wrapped in
/// `«…»` delimiters to expose exact whitespace / empty boundaries; structured
/// payloads go through [pretty] as indented JSON.
class DebugLog {
  DebugLog._();

  /// Flip to false to silence all debug output.
  static const bool enabled = true;

  /// Gate for the noisiest low-level events (every storage file read, raw SSE
  /// shapes). True by default so the console shows *everything*; flip to false
  /// to quiet exactly those noisy reads.
  static const bool verbose = true;

  /// When true, debug output goes to stderr instead of stdout.
  /// Set this in CLI/test-harness mode so stdout stays clean for JSON output.
  static bool useStderr = false;

  /// Platform-appropriate debug directory.
  ///
  /// `/tmp` does not exist on Windows, so Windows uses `%TEMP%` (or
  /// `%LOCALAPPDATA%` as fallback). macOS apps are sandboxed: `/tmp` is not
  /// writable there, so the log silently vanished and the app looked like it
  /// had no diagnostics at all. `Directory.systemTemp` is the sandboxed,
  /// writable temp directory on macOS (and correct everywhere else).
  static String get _dir {
    if (Platform.isWindows) {
      final temp = Platform.environment['TEMP'] ??
          Platform.environment['TMP'] ??
          Platform.environment['LOCALAPPDATA'];
       return p.join(temp ?? '.', 'kotoba-debug');
    }
    if (Platform.isMacOS || Platform.isAndroid) {
      try {
        return p.join(Directory.systemTemp.path, 'kotoba-debug');
      } catch (_) {
        return p.join(Directory.systemTemp.parent.path, 'kotoba-debug');
      }
    }
    return '/tmp/kotoba-debug';
  }
  static String get _file => '$_dir/console.log';

  static void log(String category, String message) {
    if (!enabled) return;
    final now = DateTime.now();
    final stamp =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}';

    final buffer = StringBuffer();
    for (final line in message.split('\n')) {
      buffer.writeln('[KOTOBADBG $stamp] $category: $line');
    }
    final out = buffer.toString();

    // ignore: avoid_print
    if (useStderr) {
      stderr.write(out);
    } else {
      print(out);
    }

    try {
      // Append every event as ONE syscall (open → write → close) so log lines
      // from concurrent isolates can never interleave mid-character.
      Directory(_dir).createSync(recursive: true);
      final f = File(_file).openSync(mode: FileMode.append);
      try {
        f.writeStringSync(out);
      } finally {
        f.closeSync();
      }
    } catch (_) {
      // Best-effort; ignore file errors.
    }
  }

  /// Logs a JSON-serializable [value] as readable, indented JSON so structured
  /// payloads (request bodies, tool results, memory state) are scannable in
  /// the console instead of one opaque mega-line.
  static void pretty(String category, Object? value) {
    if (!enabled) return;
    String text;
    if (value is String) {
      text = value;
    } else {
      try {
        text = const JsonEncoder.withIndent('  ').convert(value);
      } catch (_) {
        text = value.toString();
      }
    }
    log(category, text);
  }
}