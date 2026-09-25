import 'llm_client.dart';
import 'prompts/prompts.dart';

/// Simple conversation history. Brain manages messages directly.
class ChatSession {
  ChatSession({
    required this.client,
    this.systemPrompt = masterPrompt,
  });

  final LlmClient client;
  String systemPrompt;
  final List<Map<String, dynamic>> _messages = [];

  List<Map<String, dynamic>> get messages => List.unmodifiable(_messages);
  int get messageCount => _messages.length;

  void truncateTo(int count) {
    if (count < 0) count = 0;
    if (count >= _messages.length) return;
    _messages.removeRange(count, _messages.length);
  }

  void loadContext(List<Map<String, dynamic>> context) {
    _messages..clear()..addAll(context);
  }

  void reset() { _messages.clear(); }

  void recordReply(String text) {
    _messages.add({'role': 'assistant', 'content': text});
  }

  void addUserMessage(String text) {
    _messages.add({'role': 'user', 'content': text});
  }
}
