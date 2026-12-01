// Source-level pins for the optional online TTS provider. The live WebSocket
// path cannot run in `flutter test`, but the choice, persistence and dispatch
// points must stay wired exactly like the other optional online features.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source pins that span lines must match on both LF and CRLF checkouts.
String _source(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  late String chat;
  late String startup;
  late String theme;
  late String speech;
  late String appearance;

  setUp(() {
    chat = _source('lib/src/features/chat/chat_page.dart');
    startup = _source('lib/src/app_startup.dart');
    theme = _source('lib/src/core/theme/app_theme.dart');
    speech = _source('lib/src/core/speech/speech_service.dart');
    appearance = _source('lib/src/features/chat/appearance_settings_page.dart');
  });

  test('online TTS is opt-in and persisted under its own key', () {
    final config = _source('lib/src/core/lang/pair_config.dart');
    expect(config, contains("kConfigOnlineTts = 'onlineTts'"));
    expect(theme, contains('class OnlineTtsController'));
    expect(theme, contains('ValueNotifier<bool> enabled = ValueNotifier(false)'));
    expect(chat, contains('OnlineTtsController.setFromConfig('));
    expect(chat, contains('cfg?[kConfigOnlineTts]'));
    expect(chat, contains('_speech.setOnlineTts(_onlineTts)'));
    expect(chat, contains('if (onlineTts != null) cfg[kConfigOnlineTts] = onlineTts;'));
    // It is a starting value only; onboarding must not own the setting.
    expect(startup, contains('kConfigOnlineTts: picked.onlineTts'));
  });

  test('the settings hub exposes a switch, not a hidden constant', () {
    expect(appearance, contains('class OnlineTtsSwitch'));
    expect(chat, contains('child: OnlineTtsSwitch('));
    expect(chat, contains('unawaited(_setOnlineTts(value))'));
    expect(chat, contains('Future<void> _setOnlineTts(bool value) async'));
    expect(chat, contains('OnlineTtsController.enabled.value = value'));
  });

  test('the offline path is untouched and the online path is separate', () {
    expect(speech, contains('if (_onlineTts) {'));
    expect(speech, contains('return _speakStreamedOnline(clean'));
    expect(speech, contains('Future<SpeakResult?> _speakStreamedOnline('));
    // The offline speed/language wiring that existing tests pin is intact.
    expect(speech, contains('ttsSpeedForChunk(_activeSpeed, seg)'));
    expect(speech, contains('speed: chunkSpeed'));
    expect(speech, contains('_worker!.synthesizeStream('));
    // The online path does not need Supertonic models.
    expect(speech, contains('bool get hasVoice => _worker != null || _onlineTts;'));
  });

  test('online synthesis uses one whole-reply request and the shared queue', () {
    expect(speech, contains('_languageLabeler.label('));
    // One request for the WHOLE reply: no per-language grouping, no partial
    // replies when one of several handshakes fails, no gap between chunks.
    expect(speech, isNot(contains('groups.add(')));
    expect(speech, contains('edge.synthesize(\n        clean,'));
    expect(speech, contains('_oggQueue.add(0, _OggSegment(path, audio.durationMs, 0))'));
    expect(speech, contains('_replaySegmentsCapture.add(path)'));
    expect(speech, contains('_oggQueue.markUnavailable(0)'));
    expect(speech, contains('await _edgeTts?.close()'));
  });

  test('the Edge client keeps one connection and retries a dropped request', () {
    final edge =
        File('lib/src/core/speech/edge_tts_client.dart').readAsStringSync();
    expect(edge, contains('class _EdgeSession'));
    expect(edge, contains('Future<_EdgeSession> _ensureSession()'));
    expect(edge, contains('if (existing != null && existing.alive) return existing;'));
    expect(edge, contains('Future<Uint8List> _speakWithRetry('));
    expect(edge, contains('await _dropSession();'));
    expect(edge, isNot(contains('Duration(seconds: 30)')));
  });
}
