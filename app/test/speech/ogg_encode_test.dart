// The Windows "local TTS is silent" bug: ffmpeg was started with Process.start
// and its stderr/stdout pipes were never read. ffmpeg's banner filled the pipe,
// it stopped reading stdin, and the encode future never completed — so no
// segment ever reached the player and the watchdog ended the reply in silence.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows encodes local TTS straight to WAV, never through ffmpeg', () {
    final src = File('lib/src/core/speech/speech_service.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(
      src,
      contains('if (Platform.isWindows) {\n      return _writeWavSegment('),
      reason: 'Windows must not use OGG/ffmpeg for local speech',
    );
    expect(src, contains('Future<String?> _writeWavSegment('));
    // One-shot speak() is used by TextTutor, CustomDrill, SRS cards and
    // lookups; it must also skip the OGG conversion on Windows.
    expect(
      src,
      contains('final playablePath = Platform.isWindows\n        ? wavPath'),
      reason: 'one-shot speak must keep WAV on Windows',
    );
  });

  test('the ffmpeg encode drains both output pipes', () {
    final src = File('lib/src/core/speech/speech_service.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(
      src,
      contains('process.stdout.listen((_) {});'),
      reason: 'ffmpeg stdout must be drained or the process can block',
    );
    expect(
      src,
      contains('process.stderr.listen(stderr.add);'),
      reason: 'ffmpeg stderr must be drained; the banner alone fills the pipe',
    );
    expect(src, contains('await stderrSub.cancel();'));
    expect(
      src,
      contains('if (exitCode == 0 && File(oggPath).existsSync())'),
      reason: 'a partial ogg must never be queued as playable audio',
    );
  });
}
