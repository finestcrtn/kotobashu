/// How a chat was started. Not a switchable state: there is no indicator and
/// nothing converts a running chat from one of these to another — a mode is
/// simply the fact of how this conversation began.
enum ChatMode {
  free('free'),
  roleplay('roleplay'),

  /// The app opens the chat with a question of its own choosing and behaves as
  /// though the model had asked it.
  topic('topic'),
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
