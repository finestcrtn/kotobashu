# Kotoba LLM Brain — Current Architecture

## Model

Small local models include Qwen3.5 0.8B (`Qwen3.5-0.8B-UD-Q4_K_XL.gguf`, 559 MB);
Gemma 4 E2B is the middle option and Gemma 4 E4B the largest. See
`lib/src/core/llm/local_model.dart` for the catalogue and download pins.

## Speed

Non-streaming only. ~1.5s per request. Fast and responsive.

## Architecture

- **brain.dart**: Non-streaming only, no tools, no retries. Send → parse → return.
- **PromptRegistry / PromptManager**: universal base prompts + scoped injections, editable in Settings → Prompts.
- **modes.dart**: Mode blocks (free/learn/roleplay) with bilingual instructions.
- **PromptManager.compose**: composes the master prompt with level/personality and language injections.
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
