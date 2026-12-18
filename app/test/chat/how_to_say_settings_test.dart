// "How to say that" explains automatically by default. Turning the setting off
// must persist, flip the switch inside the open menu, and leave a manual
// "Explain translation" button in the popup instead of the second LLM call.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';

void main() {
  tearDown(() => HowToSayAutoExplainController.enabled.value = true);

  test('the config key and the default are explicit', () {
    expect(kConfigHowToSayAutoExplain, 'howToSayAutoExplain');

    HowToSayAutoExplainController.enabled.value = false;
    HowToSayAutoExplainController.setFromConfig(null);
    expect(
      HowToSayAutoExplainController.enabled.value,
      isTrue,
      reason: 'an old install keeps the automatic explanation',
    );
    HowToSayAutoExplainController.setFromConfig('false');
    expect(
      HowToSayAutoExplainController.enabled.value,
      isTrue,
      reason: 'a hand-edited value is treated as absent',
    );
    HowToSayAutoExplainController.setFromConfig(false);
    expect(HowToSayAutoExplainController.enabled.value, isFalse);
    HowToSayAutoExplainController.setFromConfig(true);
    expect(HowToSayAutoExplainController.enabled.value, isTrue);
  });

  test('boot default, menu switch and persistence are wired', () {
    final startup = File('lib/src/app_startup.dart').readAsStringSync();
    expect(startup, contains('kConfigHowToSayAutoExplain: true'));

    final page = File('lib/src/features/chat/chat_page.dart')
        .readAsStringSync();
    expect(page, contains('HowToSayAutoExplainSwitch('));
    expect(page, contains('HowToSayAutoExplainController.setFromConfig('));
    expect(page, contains('_writeConfig(howToSayAutoExplain: value)'));
    expect(page, contains('autoExplain: _howToSayAutoExplain'));
  });
}
