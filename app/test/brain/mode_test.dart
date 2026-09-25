import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/core/brain/prompts/modes.dart';

void main() {
  group('ChatMode', () {
    test('fromWire accepts only the three known modes', () {
      expect(ChatMode.fromWire('free'), ChatMode.free);
      expect(ChatMode.fromWire('roleplay'), ChatMode.roleplay);
      expect(ChatMode.fromWire('learn'), ChatMode.learn);
      expect(ChatMode.fromWire(null), isNull);
      expect(ChatMode.fromWire('gibberish'), isNull);
      expect(ChatMode.fromWire('Free'), ChatMode.free);
      expect(ChatMode.fromWire(' ROLEPLAY '), ChatMode.roleplay);
    });

    test('wire names round-trip through values', () {
      for (final m in ChatMode.values) {
        expect(ChatMode.fromWire(m.wire), m);
      }
    });
  });

  group('detectMode', () {
    test('roleplay triggers (target + native)', () {
      expect(detectMode('ロールプレイしよう'), ChatMode.roleplay);
      expect(detectMode('店員ごっこをしよう'), ChatMode.roleplay);
      expect(detectMode('レストランで演じてみよう'), ChatMode.roleplay);
      expect(detectMode('let\'s roleplay a cafe'), ChatMode.roleplay);
      expect(detectMode('act like a shop clerk'), ChatMode.roleplay);
    });

    test('learn triggers (target + native)', () {
      expect(detectMode('文法を勉強したい'), ChatMode.learn);
      expect(detectMode('なぜ「を」を使うの？'), ChatMode.learn);
      expect(detectMode('解説してください'), ChatMode.learn);
      expect(detectMode('drill my mistakes'), ChatMode.learn);
      expect(detectMode('explain grammar'), ChatMode.learn);
      expect(detectMode('teach me numbers'), ChatMode.learn);
      expect(detectMode('どういう意味？'), ChatMode.learn);
    });

    test('unclear input returns null', () {
      expect(detectMode('こんにちは。元気ですか？'), isNull);
      expect(detectMode('天気はいいですね'), isNull);
      expect(detectMode(''), isNull);
    });

    test('everyday speech with scenario-ish words stays neutral', () {
      // A generic "cafe/shop" mention is NOT roleplay — only explicit markers.
      expect(detectMode('行きましょう。カフェでコーヒーを買います。'), isNull);
      expect(detectMode('カフェでコーヒーを飲みたいです'), isNull);
    });

    test('naming a roleplay scenario still detects roleplay', () {
      expect(detectMode('ロールプレイしよう、カフェで'), ChatMode.roleplay);
      expect(detectMode('カフェで店員ごっこをしよう'), ChatMode.roleplay);
      expect(detectMode("let's roleplay cafe"), ChatMode.roleplay);
      expect(detectMode('we should act like shop clerks'), ChatMode.roleplay);
    });
  });

test('roleplay block demands a beat-1 scene introduction', () {
    // Guards the regression where the model started mid-action.
    expect(modeRoleplayBlock, contains('ON ENTRY'));
    expect(modeRoleplayBlock, contains('DURING'));
  });

  test('roleplay block keeps suggested_replies on the USER\'s side', () {
    // Guards the regression where chips repeated the AI's own line.
    expect(modeRoleplayBlock, contains('suggested_replies'));
  });

  test('roleplay block proposes first and waits for approval', () {
    expect(modeRoleplayBlock, contains('Propose a scenario'));
    expect(modeRoleplayBlock, contains('proposed_scene'));
  });
}