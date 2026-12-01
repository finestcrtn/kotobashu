// Source-level pins for the online TTS settings surface. The live WebSocket
// path is exercised by tool probes, not by unit tests.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String chat;
  late String config;
  late String theme;
  late String speech;
  late String startup;
  late String page;

  setUp(() {
    chat = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    config = File('lib/src/core/lang/pair_config.dart').readAsStringSync();
    theme = File('lib/src/core/theme/app_theme.dart').readAsStringSync();
    speech = File('lib/src/core/speech/speech_service.dart').readAsStringSync();
    startup = File('lib/src/app_startup.dart').readAsStringSync();
    page = File('lib/src/features/chat/tts_settings_page.dart').readAsStringSync();
  });

  test('persona and speed are persisted independently', () {
    expect(config, contains("kConfigOnlineTtsVoice = 'onlineTtsVoice'"));
    expect(config, contains("kConfigOnlineTtsSpeed = 'onlineTtsSpeed'"));
    expect(theme, contains('class OnlineTtsVoiceController'));
    expect(theme, contains('class OnlineTtsSpeedController'));
    expect(theme, contains('edgePersonaFromConfig(value)'));
    expect(chat, contains('OnlineTtsVoiceController.setFromConfig('));
    expect(chat, contains('OnlineTtsSpeedController.setFromConfig('));
    expect(chat, contains('cfg[kConfigOnlineTtsVoice] = onlineTtsVoice'));
    expect(chat, contains('cfg[kConfigOnlineTtsSpeed] = onlineTtsSpeed'));
    expect(startup, contains('kConfigOnlineTtsVoice: kEdgePersona'));
    expect(startup, contains('kConfigOnlineTtsSpeed: kDefaultSpeechSpeed'));
  });

  test('the service keeps its own online voice and speed', () {
    expect(speech, contains('_onlineVoice = kEdgePersona'));
    expect(speech, contains('_onlineSpeed = kDefaultSpeechSpeed'));
    expect(speech, contains('String setOnlineVoice(String persona)'));
    expect(speech, contains('double setOnlineSpeed(double v)'));
    expect(speech, contains('_activeSpeed = _onlineTts ? _onlineSpeed : _speed;'));
    // Persona is pinned once per reply so a settings tap cannot swap speaker
    // halfway through an utterance.
    expect(speech, contains('final persona = _onlineVoice;'));
    expect(speech, contains('voice: persona,'));
  });

  test('the Voice menu row opens the single TTS hub page', () {
    expect(chat, contains('TtsSettingsPage('));
    expect(chat, contains('onOnlineChanged: _setOnlineTts'));
    expect(chat, contains('onOnlineVoiceChanged: _setOnlineTtsVoice'));
    expect(chat, contains('onOnlineSpeedChanged: _setOnlineTtsSpeed'));
    expect(chat, contains('onlinePlayerFactory: OnlineVoicePreviewPlayer.new'));
    expect(page, contains("const ValueKey('tts-mode-local')"));
    expect(page, contains("const ValueKey('tts-mode-online')"));
    expect(page, contains('OnlineTtsSettingsBody('));
    expect(page, contains('VoiceSettingsBody('));
  });

  test('offline voice can be installed later from the Voice page', () {
    expect(speech, contains('Future<bool> reloadLocalVoice() async'));
    final voice =
        File('lib/src/features/chat/voice_settings_page.dart').readAsStringSync();
    expect(voice, contains('class LocalTtsDownloadCard'));
    expect(
      voice,
      contains('TtsModelCatalog.isCompleteFor(widget.paths, android: android)'),
    );
    expect(voice, contains("const ValueKey('download-local-tts')"));
    expect(voice, contains('DownloadException catch (e)'));
    expect(chat, contains('TtsModelCatalog.downloaderFor(_paths)'));
    expect(chat, contains('onLocalTtsDownloaded: () async {'));
  });

  test('online previews are generated on tap, not bundled', () {
    final preview =
        File('lib/src/features/chat/online_voice_preview.dart').readAsStringSync();
    expect(preview, contains("kOnlinePreviewPhrase = 'This is my voice.'"));
    expect(preview, contains('_client!.synthesize('));
    expect(preview, contains('voice: voice,'));
    expect(preview, contains('_generating = voice;'));
  });
}
