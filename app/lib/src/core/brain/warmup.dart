import 'llm_client.dart';
import '../debug/debug_log.dart';

/// One throwaway pre-warm request for the ACTIVE provider so the first real
/// message doesn't pay model-init/kernel warmup + a full system-prompt prefill
/// (and the online connection/TLS is already established).
///
/// It goes straight through [client]'s raw chat endpoint — never through a
/// chat session — so it can't contaminate the conversation, transcripts,
/// memory or disk. The reply is discarded; only a debug line is logged.
Future<bool> warmupBrain(
  LlmClient client,
  String systemPrompt, {
  String probe = '今日は。',
}) async {
  try {
    DebugLog.log('WARMUP', 'start (prompt=${systemPrompt.length}c)');
    await client.chatCompletion(
      messages: [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': probe},
      ],
      stream: false,
    );
    DebugLog.log('WARMUP', 'done');
    return true;
  } catch (e) {
    DebugLog.log('WARMUP', 'failed: $e');
    return false;
  }
}