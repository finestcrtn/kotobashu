// Compatibility aliases for developer tools/tests. The app itself uses
// PromptManager + PromptRegistry (core/prompts/prompt_system.dart), which owns
// the universal defaults and user overrides.
library;

import '../../prompts/prompt_system.dart';

const String masterPrompt = PromptRegistry.masterBase;
const String suggestPrompt = PromptRegistry.suggestBase;
const String translatePrompt = PromptRegistry.translateBase;
const String explainPrompt = PromptRegistry.explainBase;
const String correctPrompt = PromptRegistry.correctBase;
