# Kotoba LLM Brain — Current Architecture

## Model

LFM2.5-1.2B-Instruct-Q4_K_M (0.68 GB)
Settings: temp=0.4, top_p=0.9, top_k=40, min_p=0.05, repeat_penalty=1.1, max_tokens=512

## Speed

Non-streaming only. ~1.5s per request. Fast and responsive.

## Architecture

- **brain.dart**: Non-streaming only, no tools, no retries. Send → parse → return.
- **prompts.dart**: Master prompt with bilingual rules and JSON format.
- **modes.dart**: Mode blocks (free/learn/roleplay) with bilingual instructions.
- **brain_context.dart**: Builds system prompt from master + mode + CEFR + state.
- **chat_session.dart**: Simple message history.

## Test Results

### Free Mode
- "Hello! How are you today? こんにちは！" — bilingual, fast
- "I'm good! どうした？" — bilingual
- "Thank you! ありがとう！" — bilingual

### Speed
- 1.5s per request (non-streaming)
- No cold-start issues
- Consistent performance

## Known Limitations

1. **Bilingual inconsistency**: First reply is bilingual, subsequent replies may be Japanese-only. The 1.2B model doesn't consistently follow the bilingual rule.
2. **suggested_replies empty**: Model sometimes doesn't generate suggested_replies.
3. **Learn mode double-wrapped JSON**: Model sometimes outputs JSON inside JSON.
