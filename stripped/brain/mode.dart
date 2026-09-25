/// Stub — mode enum for future use.
enum ChatMode {
  free('free'),
  roleplay('roleplay'),
  learn('learn');

  const ChatMode(this.wire);
  final String wire;

  static ChatMode? fromWire(String? value) {
    if (value == null) return null;
    for (final m in values) {
      if (m.wire == value.trim().toLowerCase()) return m;
    }
    return null;
  }
}

ChatMode? detectMode(String text) => null;
