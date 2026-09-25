import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../debug/debug_log.dart';

/// Downloads, verifies and locates the local Qwen GGUF model so the app can
/// run fully offline after first setup.
///
/// The model is streamed to a temp file and atomically renamed into place once
/// a size check passes, so a failed/interrupted download never leaves a partial
/// model at the final path.
class LlmModelManager {
  LlmModelManager({
    required this.directory,
    this.fileName = defaultFileName,
    this.baseUri = defaultBaseUri,
    this.expectedBytes,
  });

  /// Directory that will hold `models/qwen3/<fileName>`.
  final Directory directory;
  final String fileName;

  /// Hugging Face `resolve/main` URL prefix (without the file name).
  final String baseUri;

  /// Expected total size in bytes; when set the download is verified against
  /// it (to detect a truncated/intercepted download). null skips the check.
  final int? expectedBytes;

  static const defaultFileName = 'gemma-4-E4B-it-QUASAR-Q4_0.gguf';
  static const defaultBaseUri =
      'https://huggingface.co/QUASAR-QAT/gemma-4-E4B-it-QUASAR-Q4_0-GGUF/resolve/main/';

  /// The absolute path where the model should live.
  String get path => p.join(directory.path, 'models', 'qwen3', fileName);

  /// True if the model file already exists and is non-empty.
  Future<bool> exists() async => File(path).existsSync() && File(path).lengthSync() > 0;

  /// Ensures the model exists at [path], downloading it if necessary.
  /// [onProgress] is called with a 0..1 fraction once at least one byte is
  /// received.
  Future<String> ensure({
    void Function(double progress)? onProgress,
    HttpClient? client,
  }) async {
    if (await exists()) {
      DebugLog.log('MODEL-MGR', 'exists «$path»');
      return path;
    }

    DebugLog.log('MODEL-MGR', 'downloading «$fileName» → «$path»');
    final dir = Directory(p.dirname(path));
    await dir.create(recursive: true);

    final hc = client ?? (HttpClient()..userAgent = 'kotoba/1.0');
    final tmp = File('$path.tmp');
    try {
      final url = Uri.parse('${baseUri.toString().replaceAll(RegExp(r'/+$'), '')}/$fileName');
      final request = await hc.getUrl(url);
      final response = await request.close();

      if (response.statusCode != 200) {
        throw StateError('Model download failed (HTTP ${response.statusCode}) for '
            '$fileName. Check your connection and try again.');
      }

      var total = expectedBytes;
      if (total == null || total <= 0) {
        final cl = response.contentLength;
        total = (cl > 0)
            ? cl
            : int.tryParse(
                  (response.headers.value('x-linked-size') ?? '').trim()) ??
                0;
      }

      final sink = tmp.openSync(mode: FileMode.writeOnly);
      var received = 0;
      try {
        await for (final chunk in response) {
          sink.writeFromSync(chunk);
          received += chunk.length;
          if (onProgress != null && total > 0) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
      } finally {
        sink.flushSync();
        sink.closeSync();
      }

      if (expectedBytes != null && received != expectedBytes) {
        throw StateError('Downloaded model size mismatch ($received vs '
            '$expectedBytes bytes) — download was truncated. Please retry.');
      }

      await tmp.rename(path);
      DebugLog.log('MODEL-MGR', 'verified + renamed «$fileName» bytes=$received');
      return path;
    } finally {
      hc.close(force: true);
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }
}
