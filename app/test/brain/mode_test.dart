// Modes are chosen explicitly at chat creation (ModeChooser), not detected
// from the user's words. The old detectMode()/modeBlock tests covered an
// abandoned feature and were removed; these two pin the live wire contract of
// the ChatMode enum used by sessions and the chooser.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/mode.dart';

void main() {
  group('ChatMode', () {
    test('fromWire accepts only the known modes', () {
      expect(ChatMode.fromWire('free'), ChatMode.free);
      expect(ChatMode.fromWire('roleplay'), ChatMode.roleplay);
      expect(ChatMode.fromWire('learn'), ChatMode.learn);
      expect(ChatMode.fromWire('topic'), ChatMode.topic);
      expect(ChatMode.fromWire(null), isNull);
      expect(ChatMode.fromWire('gibberish'), isNull);
      expect(ChatMode.fromWire('Free'), ChatMode.free);
      expect(ChatMode.fromWire(' ROLEPLAY '), ChatMode.roleplay);
    });

    test('wire names round-trip through every value', () {
      for (final m in ChatMode.values) {
        expect(ChatMode.fromWire(m.wire), m);
      }
    });
  });
}
