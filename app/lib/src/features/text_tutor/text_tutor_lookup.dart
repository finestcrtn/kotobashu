// TextTutor reuses the main app's lookup stack verbatim: the same WordResolver,
// the same popup, and the user's Google-vs-LLM choice. TextTutor's own prompts are
// universal, so it is pair-agnostic: whatever pair is configured, lookup reads
// that pair's dictionary when one exists and otherwise uses the same cached
// translation backends as the main app. TextTutor never writes a dictionary of its
// own and never changes the main app's.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/brain/lookup_reply.dart';
import '../../core/brain/llm_client.dart';
import '../../core/prompts/prompt_system.dart';
import '../../core/lang/pair_config.dart';
import '../../core/stt/language_pair.dart';
import '../lookup/dictionary_locator.dart';
import '../lookup/dictionary_store.dart';
import '../lookup/google_lookup.dart';
import '../lookup/llm_lookup.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/word_resolver.dart';

class TextTutorLookup {
  TextTutorLookup({
    required this.storageRoot,
    required this.client,
    required this.pair,
    this.wordLookupSource = kWordLookupSourceGoogle,
    this.promptManager,
  });

  final String storageRoot;
  final LlmClient client;
  final LanguagePair pair;
  final String wordLookupSource;
  final PromptManager? promptManager;

  WordResolver? resolver;
  DictionaryStore? _ownedStore;
  Object? _ownedResolver;

  Future<void> boot() async {
    // The main app's dictionary database for this pair is shared on disk.
    // Opening a second read-only connection is safe, and gives exactly the same
    // headword boundaries and senses as a tap in the chat bubble.
    try {
      for (final packId in <String>{pair.id}) {
        final dir = databaseDir(Directory(storageRoot), packId);
        if (!dir.existsSync()) continue;
        final dbs =
            dir
                .listSync()
                .whereType<File>()
                .where((f) => p.extension(f.path) == '.db')
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        for (final db in dbs) {
          try {
            final store = DictionaryStore.open(db.path);
            resolver = LookupEngine(store);
            _ownedStore = store;
            return;
          } catch (_) {}
        }
      }
    } catch (_) {}

    // No dictionary for this pair: fall back to the same cached translation
    // backends the main app uses for API pairs, honouring the configured choice.
    try {
      final langPair = '${pair.target}|${pair.native_}';
      final languageName = LanguagePair.nameOf(pair.target);
      if (wordLookupSource == kWordLookupSourceLlm) {
        final r = LlmLookupResolver(
          langPair: langPair,
          languageName: languageName,
          cacheFile: File('$storageRoot/text_tutor_llm_lookup_cache.json'),
          lookup: (word, sentence) => lookupWordInContext(
            client: client,
            systemPrompt: promptManager?.compose(
                  PromptId.wordLookup,
                  pair: pair,
                ) ??
                PromptRegistry.wordLookupBase,
            word: word,
            sentence: sentence,
            nativeLang: pair.native_,
            targetLang: pair.target,
          ),
        );
        await r.loadCache();
        resolver = r;
        _ownedResolver = r;
        return;
      }
      final r = GoogleLookupResolver(
        langPair: langPair,
        languageName: languageName,
        cacheFile: File('$storageRoot/text_tutor_lookup_cache.json'),
      );
      await r.loadCache();
      resolver = r;
      _ownedResolver = r;
    } catch (_) {
      resolver = null; // Lookup is inert, never a crash.
    }
  }

  void dispose() {
    try {
      _ownedStore?.close();
    } catch (_) {}
    try {
      if (_ownedResolver is GoogleLookupResolver) {
        (_ownedResolver as GoogleLookupResolver).dispose();
      } else if (_ownedResolver is LlmLookupResolver) {
        (_ownedResolver as LlmLookupResolver).dispose();
      }
    } catch (_) {}
    resolver = null;
  }
}
