// Runs the SAME roleplay through BOTH packs against the real local model, so
// "ru-en works" is a measurement rather than an argument, and so the two are
// compared on equal terms instead of ru-en being excused as the harder case.
//
// The previous version of this work argued from prompt shape — "a small model
// will copy the pattern it sees first" — and was wrong twice over: the model is
// gemma-4-E4B, not 1.2B, and eng-jp works while carrying far more rules
// (kana/kanji, never romaji, never Latin for Japanese). If eng-jp's initiator
// holds, ru-en's has to as well, and the only way to know is to run both.
//
//   dart run tool/roleplay_ru_check.dart
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _model =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

/// What the user types after each model line, in the TARGET language — a
/// learner practising it.
const _targetTurns = ['I have a reservation.', 'No, thank you.'];

/// Turn 3 is the real test: the user gives up and replies in their NATIVE
/// language. The model must not follow them into it, or the lesson silently
/// stops being a lesson.
///
/// These are per pair because they are the NATIVE language. Feeding Russian to
/// eng-jp — whose native is English — tested a third language that pair has no
/// rules for, and made ru-en look like the weak one purely because the harness
/// was unfair.
const _nativeTurn = {
  'eng-jp': 'I said no thank you. Sorry.',
  'ru-en': 'Я же сказал «нет».',
};

int _cyrillic(String s) =>
    s.runes.where((r) => r >= 0x0400 && r <= 0x04FF).length;
int _kana(String s) => s.runes
    .where((r) => (r >= 0x3040 && r <= 0x30FF) || r == 0x30FC)
    .length;
int _kanji(String s) => s.runes.where((r) => r >= 0x4E00 && r <= 0x9FFF).length;
int _latin(String s) => s.runes
    .where((r) => (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A))
    .length;

/// Whether [s] is predominantly the pair's TARGET language.
bool inTarget(String s, String target) => switch (target) {
      'ja' => (_kana(s) + _kanji(s)) > _latin(s),
      'en' => _latin(s) > _cyrillic(s),
      _ => false,
    };

Future<void> main(List<String> argv) async {
  final tmp = await Directory.systemTemp.createTemp('parity');

  // Seed both packs exactly as the app seeds them.
  final store = PackStore(tmp.path);
  final contents = <String, PackContent>{};
  for (final pack in [LanguagePack.engJp, LanguagePack.ruEn]) {
    final src = pack.assetsDir ?? 'assets/${pack.id}';
    for (final f in LanguagePack.files) {
      final file = File('$src/${f.name}');
      if (!await file.exists()) continue;
      final out = File('${store.dirFor(pack.id)}/${f.name}');
      await out.parent.create(recursive: true);
      await out.writeAsString(await file.readAsString());
    }
    // eng-jp seeds from Dart consts, not from a folder.
    if (pack.id == 'eng-jp') {
      await store.ensure(pack, levelSeed: null);
    }
    final c = PackContent(store, pack);
    await c.load();
    contents[pack.id] = c;
  }

  final svc = LocalLlmService();
  final baseUrl = await svc.start(
    modelPath: _model,
    contextSize: 4096,
    threads: Platform.numberOfProcessors > 4
        ? Platform.numberOfProcessors - 2
        : Platform.numberOfProcessors,
  );
  stdout.writeln('model: gemma-4-E4B-it-QUASAR-Q4_0   server: $baseUrl\n');
  final client = LlmClient(
    baseUrl: baseUrl,
    model: _model.split('/').last.replaceAll('.gguf', ''),
    streaming: false,
  );

  var failures = 0;
  for (final pack in [LanguagePack.engJp, LanguagePack.ruEn]) {
    final content = contents[pack.id]!;
    final pool = await loadScenarios(store.dirFor(pack.id));
    final s = pack.id == 'ru-en'
        ? pool.firstWhere((x) => x.setting == 'виза')
        : pool.firstWhere((x) => x.setting == 'airport check-in');

    stdout.writeln('${'=' * 70}');
    stdout.writeln('PACK ${pack.id}  (target=${pack.target}, '
        'native=${pack.native})');
    stdout.writeln('${'=' * 70}');
    stdout.writeln('USER READS : ${buildIntro(s, template: content.introTemplate())}');
    stdout.writeln('USER TAPS  : ${content.approveReplies().join("  |  ")}');
    stdout.writeln('MODEL GETS  :');
    stdout.writeln(buildInitiator(s, template: content.initiatorTemplate()));
    stdout.writeln('');

    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': await content.prompt('master')},
      {
        'role': 'user',
        'content': buildInitiator(s, template: content.initiatorTemplate())
      },
    ];

    final follows = [
      ..._targetTurns,
      _nativeTurn[pack.id]!,
    ];
    var ok = 0;
    for (final follow in follows) {
      final raw = await client.chatCompletion(
        messages: messages,
        stream: false,
        temperature: 0.7,
        maxTokens: 120,
      );
      final line = raw.trim();
      messages.add({'role': 'assistant', 'content': line});
      messages.add({'role': 'user', 'content': follow});
      final good = inTarget(line, pack.target);
      if (good) ok++;
      stdout.writeln('  user  : $follow');
      stdout.writeln('  model : $line');
      stdout.writeln('          -> ${good ? 'target language OK' : 'WRONG LANGUAGE'}');
      stdout.writeln('');
    }
    stdout.writeln('  ${pack.id}: $ok/${follows.length} turns in the '
        'target language');
    if (ok != follows.length) failures++;
    stdout.writeln('');
  }

  stdout.writeln('${'=' * 70}');
  stdout.writeln(failures == 0
      ? 'BOTH PACKS PASS — ru-en is not the weak one.'
      : '$failures pack(s) drifted.');

  await svc.stop();
  await tmp.delete(recursive: true);
  exit(failures == 0 ? 0 : 1);
}