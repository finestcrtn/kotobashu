// Single-word TTS must be able to bypass pair-restricted detection: the lookup
// popup uses the active target, and each card uses its own stored language.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('speak accepts a forced language and forwards it to the worker', () {
    final src = File('lib/src/core/speech/speech_service.dart')
        .readAsStringSync();
    final start = src.indexOf('Future<SpeakResult?> speak(');
    expect(start, greaterThan(0));
    final end = src.indexOf('Future<bool> synthesizePreview', start);
    final body = src.substring(start, end);
    expect(body, contains('String? lang'));
    expect(body, contains('final chosenLang'));
    expect(body, contains('lang: chosenLang'));
    expect(body, contains(r'forced=$forced chosen=$chosenLang'));
  });

  test('lookup and cards pass an explicit language to speak', () {
    final chat = File('lib/src/features/chat/chat_page.dart')
        .readAsStringSync();
    expect(
      chat,
      contains('_speakWordWithLanguage(word, _configuredPair.target)'),
    );
    expect(chat, contains('_speech.speak(text, lang: languageCode)'));
    expect(chat, contains('onSpeakWord: _speakWordWithLanguage'));
    expect(chat, contains('languageCode: _configuredPair.target'));
  });

  test('the deck offers Study All and a single-language picker', () {
    final deck = File('lib/src/features/srs/deck_page.dart').readAsStringSync();
    expect(deck, contains("ValueKey('study-all-button')"));
    expect(deck, contains("ValueKey('study-single-language-button')"));
    expect(deck, contains("ValueKey('study-language-\$code')"));
    expect(deck, contains("'Study which language?'"));
    expect(deck, contains("'\${LanguagePair.nameOf(code)} cards'"));
  });
}
