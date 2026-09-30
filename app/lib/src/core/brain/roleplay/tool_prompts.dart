// Hidden roleplay tool prompts — used ONLY by the two 0-context LLM "tool"
// calls that resolve the user's reply after the mode intro. These never touch
// the chat session and never use the master prompt.
//
// 1. [approvalToolPrompt] — binary classifier: did the user approve the
//    proposed scenario ("yes") or propose their own ("no")? Strict one-word
//    answer so parsing is trivial.
// 2. [createSettingToolPrompt] — extracts the 4 scenario values from the
//    user's own proposal into one strict JSON object.
//
// Several variants of each are kept here because they were measured headlessly
// against labeled user messages (tool/roleplay_eval.dart) on the real local
// model; the best scorer is wired to the *_ToolPrompt const. Re-run the eval
// before changing the active variant.

/// APPROVAL — variant A: strict classifier, no examples, rules first.
const approvalPromptVariantA = '''
You are a strict classifier in a roleplay app. Read the user's message and decide: does it ACCEPT the proposed roleplay scenario, or does it PROPOSE a different scenario of its own?

Acceptance = the user agrees with the proposed scenario and wants to start (e.g. "yes", "ok", "go", "sure", "let's do it").
Own proposal = the user does not accept and names or describes their own topic, place, or scene instead (this includes a single word like "cafe" or "airport", or a whole scenario description).

Reply with exactly one word: "yes" if the message accepts, "no" if the user proposes something of their own. Nothing else.
''';

/// APPROVAL — variant B: examples first, still strict one-word output.
const approvalPromptVariantB = '''
Classify the user message in a roleplay flow:
- "yes" = the user approves the proposed scenario and wants to start.
- "no" = the user does not approve and suggests their own scenario/topic instead. Naming just a place ("cafe", "airport") is a suggestion, so answer "no".

Examples:
"yes" -> yes
"ok" -> yes
"go" -> yes
"good" -> yes
"sure, let's do it" -> yes
"cafe" -> no
"airport" -> no
"let's do a divorcing couple" -> no
"how about a train station" -> no

Reply ONLY with one word: yes or no.
''';

/// APPROVAL — variant C: user message inline near the end, answer pinned last.
const approvalPromptVariantC = '''
A roleplay partner proposed a scenario (for example a cafe). Now the user replies. Give a one-word answer:
yes = the user approves the proposed scenario and wants to start.
no = the user suggests their own scenario or topic instead (even a single word like "cafe" is a suggestion).

The user's message:
{message}

Your answer must be exactly "yes" or "no". Nothing else.
''';

/// APPROVAL — variant D: anchors the decision to the ACTUAL proposed scenario,
/// so "airport" or "let's do an airport instead" is clearly a change → no.
const approvalPromptVariantD = '''
The app proposed this roleplay scenario to the user:
Proposed setting: {setting}
App role: {llm_role}
User role: {user_role}

The user just replied: "{message}"

Decide: does the user ACCEPT the proposed scenario and want to start?
- Answer "yes" if the user agrees, or says something like ok, go, good, sure, let's do it, approve.
- Answer "no" if the user instead proposes or describes a DIFFERENT scenario, topic, or setting — naming any other place or scene counts as their own suggestion.

Reply with exactly one word: yes or no. Nothing else.
''';

/// SETTING — variant A: 4-key JSON, short definitions, roles may be inferred.
const createSettingPromptVariantA = '''
Extract roleplay scenario details from the user's message. Fill in exactly this JSON object, all four keys, no other text:
{"setting": "", "llm_role": "", "user_role": "", "setting_description": ""}

- setting: the place or situation (somewhere language learners could really encounter)
- llm_role: the role of the app in the scene
- user_role: the role of the user in the scene
- setting_description: a short clause describing the scene (what is happening or just happened)

Use only information from the user's message; if a role is not given, choose an obvious one for the setting. Reply with ONLY the JSON object.
''';

/// SETTING — variant B: numbered keys + one worked example.
const createSettingPromptVariantB = '''
You extract a roleplay scenario from a user message. Reply ONLY with a JSON object with exactly these 4 keys:
1. "setting" - the place or situation
2. "llm_role" - the role of the app in the scene
3. "user_role" - the role of the user in the scene
4. "setting_description" - a short clause describing the scene

If the user did not state a role, pick the most natural role for the setting.

Example:
"let's do a cafe, you're the barista and I'm the customer" ->
{"setting": "cafe", "llm_role": "barista", "user_role": "customer", "setting_description": "a customer walks into the cafe"}

Reply with only the JSON object, nothing else.
''';

/// SETTING — variant C: message inline first, JSON spec last (anchor).
const createSettingPromptVariantC = '''
The user's message:
{message}

Extract the roleplay scenario it proposes into exactly this JSON object (all four keys):
{"setting": "", "llm_role": "", "user_role": "", "setting_description": ""}

- setting: the place or situation
- llm_role: the role of the app in the scene
- user_role: the role of the user in the scene
- setting_description: a short clause describing the scene

Reply with ONLY the JSON object, nothing else.
''';

/// SETTING — variant D: B + an explicit you/I role-mapping rule (fixes the
/// swapped/inferred roles seen in B's tests).
const createSettingPromptVariantD = '''
You extract a roleplay scenario from a user message. Reply ONLY with a JSON object with exactly these 4 keys:
1. "setting" - the place or situation
2. "llm_role" - the role of the APP in the scene (what the user asks the app to play)
3. "user_role" - the role of the USER in the scene (what the user says about themselves)
4. "setting_description" - a short clause describing the scene

Role mapping rule: if the user says "you are X" or "you'll be X", X is llm_role. If they say "I am Y" or "I'm Y", Y is user_role. If a role is not given, choose the most natural one for the setting.

Example:
"let's do a cafe, you're the barista and I'm the customer" ->
{"setting": "cafe", "llm_role": "barista", "user_role": "customer", "setting_description": "a customer walks into the cafe"}

Reply with only the JSON object, nothing else.
''';

/// Active approval tool prompt (best measured variant — see roleplay_eval).
/// Variant B wins every eval round (64–67% alone; 34/34 with the
/// suggestion-signal guard in RoleplayTools.classifySuggestionSignal).
const approvalToolPrompt = approvalPromptVariantB;

/// Active create-setting tool prompt (best measured variant — see roleplay_eval).
/// Variant B: 33/36 keys (91%) — the two misses are role-inference edge cases
/// that still degrade to a playable scenario.
const createSettingToolPrompt = createSettingPromptVariantB;

/// APPROVAL — variant E: default-to-no framing. LFM2.5-1.2B (the model in
/// use when this was measured; the app now runs gemma-4-E4B) over-says
/// "yes" when it sees any roleplay/suggestion sentence; this biases it the
/// other way by listing what counts as approval explicitly.
const approvalPromptVariantE = '''
You are a strict filter for a roleplay app. The app has already proposed a scenario to the user. The user just replied.

Reply "no" UNLESS the reply is clearly a simple approval of what was proposed.
Approval looks like one of these: yes, ok, okay, go, good, sure, perfect, sounds good, let's go, go ahead, start, approve, yes please, うん, いいよ.
Anything else — especially naming or describing any place, scene, or roleplay idea ("cafe", "airport", "let's do a train station", "how about a bakery") — is "no".

The user's reply: "{message}"
Reply with exactly the single word "yes" or "no". Nothing else.
''';

/// Map for the eval harness: variant name -> prompt, per tool.
const approvalPromptVariants = <String, String>{
  'A': approvalPromptVariantA,
  'B': approvalPromptVariantB,
  'C': approvalPromptVariantC,
  'D': approvalPromptVariantD,
  'E': approvalPromptVariantE,
};

const createSettingPromptVariants = <String, String>{
  'A': createSettingPromptVariantA,
  'B': createSettingPromptVariantB,
  'C': createSettingPromptVariantC,
  'D': createSettingPromptVariantD,
};