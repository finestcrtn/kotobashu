import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/memory/mistake_bank.dart';
import 'package:kotoba/src/core/brain/tools/update_mistake_bank.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('kotoba_banktool_');
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('tool writes mistakes (merge) and resolves them, persisting', () async {
    final bank = MistakeBank('${dir.path}/mistakes.md');
    await bank.load();
    final tool = UpdateMistakeBankTool(bank);

    await tool.execute({
      'errors': [
        {'said': 'パンの食べます', 'should_say': 'パンを食べます', 'why': 'particle を'},
        {'said': 'パンの食べます', 'should_say': 'パンを食べます', 'why': 'particle を'},
        {'said': 'Bは', 'should_say': 'Ｂは', 'why': 'full-width'}
      ],
    });
    expect(bank.entries, hasLength(2));
    expect(bank.entries[0].count, 2);

    // Reload from disk: the tool saved it.
    final reloaded = MistakeBank('${dir.path}/mistakes.md');
    await reloaded.load();
    expect(reloaded.entries, hasLength(2));

    await tool.execute({
      'resolved': [
        {'said': 'パンの食べます', 'should_say': 'パンを食べます'},
      ],
    });
    expect(bank.entries, hasLength(1));
    expect(bank.entries.single.said, 'Bは');
  });

  test('empty call is a no-op', () async {
    final bank = MistakeBank('${dir.path}/mistakes.md');
    await bank.load();
    final tool = UpdateMistakeBankTool(bank);
    await tool.execute(const {});
    expect(bank.isEmpty, isTrue);
  });
}