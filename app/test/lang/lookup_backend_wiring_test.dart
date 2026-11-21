// Regressions from the "word lookup source" feature:
//  * a dictionary-backed pair must ALWAYS use its dictionary, whatever the
//    API/LLM source setting says;
//  * switching pairs must never leave the previous pair's resolver installed
//    (that produced "no definition in French" on ru-en and LLM cards on pairs
//    that have their own dictionary);
//  * the source setting must remain visible in settings for every pair.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dictionary pairs keep their backend regardless of the source setting',
      () {
    final packs = File('lib/src/core/lang/language_pack.dart').readAsStringSync();
    // No pack that owns a dictionary may set the Google backend.
    expect(packs, contains("id: 'eng-jp'"));
    expect(packs, contains("id: 'ru-en'"));
    // Their consts must not override lookupBackend; the default is dictionary.
    for (final id in ['eng-jp', 'ru-en']) {
      final start = packs.indexOf("id: '$id'");
      expect(start, greaterThan(-1));
      final end = packs.indexOf(');', start);
      final body = packs.substring(start, end);
      expect(body, isNot(contains('lookupBackend:')),
          reason: '$id must keep the dictionary default');
    }
  });

  test('every pair switch clears lookup state before choosing a backend', () {
    final src =
        File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    expect(src, contains('void _clearLookupResolvers()'));
    final helper = src.indexOf('void _clearLookupResolvers()');
    final ensure = src.indexOf('Future<void> _ensureDictionary()');
    final backend = src.indexOf('final backend = effectiveLookupBackend(');
    expect(ensure, greaterThan(helper));
    expect(backend, greaterThan(ensure));
    // The reset must be the first thing done after the backend is known, so
    // early returns in the dictionary branch cannot leave a stale resolver.
    final afterBackend = src.substring(backend, backend + 240);
    expect(afterBackend, contains('_clearLookupResolvers();'));
    // A user-created pack has no Dart flag: a zip in its own folder turns on
    // local lookup. A shipped pack must NEVER be switched by a stray file.
    expect(afterBackend, contains('hasLocalDictionary:'));
    expect(afterBackend, contains('!packs.pack.shipped'));

    // The source setting is only allowed to choose between the two API
    // backends; it must never be consulted on the dictionary path.
    final dictStart = src.indexOf('// Local Yomitan dictionary.');
    final dictEnd = src.indexOf('void _openLookupStore', dictStart);
    final dictBranch = src.substring(dictStart, dictEnd);
    expect(dictBranch, isNot(contains('_wordLookupSource')));
    expect(dictBranch, isNot(contains('LookupBackend.llm')));
    expect(dictBranch, isNot(contains('LlmLookupResolver')));
  });

  test('switching lookup source rebuilds the bubbles with the new resolver', () {
    final chat =
        File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    final handler = chat.indexOf('Future<void> _setWordLookupSource(');
    final end = chat.indexOf('Future<void> ', handler + 20);
    final body = chat.substring(handler, end);
    expect(body, contains('await _ensureDictionary();'));
    // A rebuild AFTER the swap is required: LookableText stores the resolver
    // in a widget field, so without it the current chat keeps using the old
    // (disposed) resolver and every tap is a no-op until the chat is reopened.
    expect(
      body.indexOf('await _ensureDictionary();'),
      lessThan(body.indexOf('setState(() {})', body.indexOf('await _ensureDictionary();'))),
      reason: 'setState must come after the resolver swap',
    );
  });

  test('the lookup source toggle is shown for every pair', () {
    final hub =
        File('lib/src/features/chat/llm_settings_page.dart').readAsStringSync();
    expect(hub, isNot(contains('pairUsesApi')));
    expect(hub, contains("const ValueKey('lookup-source-google')"));
    expect(hub, contains("const ValueKey('lookup-source-llm')"));

    final chat =
        File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    expect(chat, contains('WordLookupSourceSwitch('));
    final toggle = chat.indexOf('WordLookupSourceSwitch(');
    final before = chat.substring(toggle - 400, toggle);
    expect(before, isNot(contains('lookupBackend')),
        reason: 'the popup toggle must not be gated on the pack backend');
  });
}
