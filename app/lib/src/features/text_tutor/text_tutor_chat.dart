// Per-chunk tutor conversation. Each chunk owns one ChatSession, so its context
// really is tied to that chunk: going back restores it, going to another chunk
// starts fresh. The chunk is sent ONLY with the first question; follow-ups send
// just the learner's words and rely on the retained context.
library;

import '../../core/brain/chat_session.dart';
import '../../core/brain/llm_client.dart';
import 'text_tutor_prompts.dart';
import 'text_tutor_session.dart';

class TextTutorChat {
  TextTutorChat(
    this._client, {
    required this.nativeLanguage,
    required this.targetLanguage,
    required this.targetCode,
  }) : _session = ChatSession(
         client: _client,
         systemPrompt: fillTextTutorPrompt(
           textTutorPrompt,
           nativeLanguage: nativeLanguage,
           targetLanguage: targetLanguage,
           targetCode: targetCode,
         ),
       );

  final LlmClient _client;
  final String nativeLanguage;
  final String targetLanguage;
  final String targetCode;
  final ChatSession _session;

  bool get isEmpty => _session.messageCount == 0;

  List<Map<String, dynamic>> get context => _session.messages;

  /// Rebuilds a chunk's context from its stored transcript. The transcript
  /// keeps what the learner SAW (the plain question), so the first user turn is
  /// re-wrapped with {chunk} here — exactly the shape the live initial call
  /// sent. Follow-up turns stay plain text.
  void restoreContext(List<TextTutorTurn> turns, {required String chunk}) {
    final restored = <Map<String, dynamic>>[];
    var firstUser = true;
    for (final t in turns) {
      if (t.role != 'user' && t.role != 'assistant') continue;
      var content = t.text;
      if (t.role == 'user' && firstUser) {
        firstUser = false;
        content = fillTextTutorPrompt(
          textTutorInitialMessage,
          nativeLanguage: nativeLanguage,
          targetLanguage: targetLanguage,
          targetCode: targetCode,
          chunk: chunk,
          msg: t.text,
        );
      }
      restored.add({'role': t.role, 'content': content});
    }
    _session.loadContext(restored);
  }

  /// Sends one question. [initial] injects the chunk into the first message
  /// only; every later question is sent as plain text.
  Future<String> ask(
    String msg, {
    required String chunk,
    required bool initial,
    CancelToken? cancelToken,
  }) async {
    final trimmed = msg.trim();
    if (trimmed.isEmpty) return '';
    final sendText = initial
        ? fillTextTutorPrompt(
            textTutorInitialMessage,
            nativeLanguage: nativeLanguage,
            targetLanguage: targetLanguage,
            targetCode: targetCode,
            chunk: chunk,
            msg: trimmed,
          )
        : fillTextTutorPrompt(
            textTutorFollowUpMessage,
            nativeLanguage: nativeLanguage,
            targetLanguage: targetLanguage,
            targetCode: targetCode,
            msg: trimmed,
          );

    final before = _session.messageCount;
    _session.addUserMessage(sendText);
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': _session.systemPrompt},
      ..._session.messages,
    ];
    try {
      final raw = await _client.chatCompletion(
        messages: messages,
        stream: false,
        temperature: 0.4,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled ?? false) {
        throw const LlmCancelledException();
      }
      final trimmedRaw = raw.trim();
      final reply = cleanTextTutorOutput(
        trimmedRaw,
        japanese: targetCode == 'ja',
      );
      if (reply.isEmpty) throw StateError('TextTutor tutor returned no text');
      _session.recordReply(reply);
      return reply;
    } catch (e) {
      _session.truncateTo(before);
      rethrow;
    }
  }
}
