/// Roleplay INITIATOR prompt variants — the "user message" the app fabricates
/// after the hidden tool calls succeed, using the 4 scenario values
/// ({setting}, {llm_role}, {user_role}, {setting_description}). This is the
/// FIRST real session message (master prompt + this user message), and it
/// steers the WHOLE roleplay: role adherence, language stability across many
/// turns, suggestion perspective, naturalness.
///
/// Unlike the tool prompts (measured once), the initiator must hold up over
/// MULTIPLE turns — measured multi-turn by `tool/roleplay_qc.dart` (read the
/// replies, not just the first one).
///
/// The multi-turn rounds were run on LFM2.5-1.2B. The app now runs
/// gemma-4-E4B-it-QUASAR-Q4_0, and `tool/roleplay_ru_check.dart` re-checks
/// both shipped packs against it, because a number measured on one model says
/// nothing about another — which is exactly the mistake of treating "it is a
/// small model" as an explanation for a prompt that had not been run.
library;

/// Minimal shape of a roleplay scenario the initiator filler needs. Kept here
/// (not imported from scenario.dart) so the tools/prompts file has no
/// dependency on the data file — `RpScenario` implements this in scenario.dart.
abstract interface class RpScenarioLike {
  String get setting;
  String get llmRole;
  String get userRole;
  String get settingDescription;
}

/// A — baseline (the original, known to "work" only for the first turn).
const rpInitiatorVariantA = '''
let's roleplay a skit in japanese. real life like conversation, setting: {setting}. you are the {llm_role}, I am the {user_role}. {setting_description}. you start.
''';

/// B — hard anti-dual-role rule + both fields japanese + short replies.
const rpInitiatorVariantB = '''
let's roleplay in japanese. we are at a {setting}: {setting_description}. you are the {llm_role}, I am the {user_role}.
Rules for your "reply": speak ONLY as the {llm_role} — never write any line for me, never quote me, no speaker names, no colons. keep it 1-2 short natural sentences of plain spoken japanese, and end with a short question or prompt for me. stay in character as the {llm_role} for the whole conversation, always in japanese.
Rules for "suggested_reply": a short japanese line for MY character ({user_role}) to say next — from my perspective, not yours.
you start.
''';

/// C — concise version of B (fewer tokens to confuse the small model).
const rpInitiatorVariantC = '''
let's roleplay in japanese — setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role}, never speaking for anyone else. 1-2 short sentences, casual spoken japanese, no script labels, no quotes. end with a question for me. suggested_reply = a natural japanese phrase i ({user_role}) would say next. you start now.
''';

/// D — conversation-framing (not a script), perspective spelled out for both
/// fields, format-anchored instruction ordering.
const rpInitiatorVariantD = '''
let's roleplay a real conversation in japanese, like two people actually talking. place: {setting}. you: {llm_role}. me: {user_role}. {setting_description}
you must only ever produce your OWN line as {llm_role} — plain conversational japanese, 1-2 short sentences, and never reply for me. end your line with a short question or prompt to keep the conversation going. the suggested_reply field is what I say next: write it as {user_role}, in japanese, never as your own line. you start.
''';

/// E — explicit "not a script" + full rule list, repeated perspective rule.
const rpInitiatorVariantE = '''
let's roleplay in japanese. this is a real conversation, not a script: we are at {setting}, you are the {llm_role}, I am the {user_role}. {setting_description}
Rules for every reply: only your own line as {llm_role}; plain spoken japanese; 1-3 short sentences; no names, labels, colons, quotes or stage directions; always end with a question or prompt for me.
Rules for suggested_reply: a short natural japanese line that I ({user_role}) would say next, from my perspective.
stay in character as the {llm_role} the whole time. you start.
''';

/// Map for the QC harness: name -> template.
const rpInitiatorVariants = <String, String>{
  'A': rpInitiatorVariantA,
  'B': rpInitiatorVariantB,
  'C': rpInitiatorVariantC,
  'D': rpInitiatorVariantD,
  'E': rpInitiatorVariantE,
};

// Round-2 candidates (short initiators ONLY — long rule lists broke JSON in
// the round-1 sweep). Goal: keep C's format stability and ADD a surgical
// "suggestion = the CUSTOMER's line" rule, because in round-1 every variant
// wrote suggested_reply in the LLM-role's voice 6/7 turns.

/// BASELINE reference for round 2 (round-1 champion style, unchanged).
const rpInitiatorVariantC2 = rpInitiatorVariantC;

/// F — C's short format + explicit customer-voice rule for the suggestion.
const rpInitiatorVariantF = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role}, in short natural spoken japanese, 1-2 sentences, and end with a short question for me. never speak for me. suggested_reply is what I say NEXT: write one short japanese line from MY side as the {user_role} — what I ask or answer, not what you say. you start now.
''';

/// G — minimal touch on the known-good A phrasing: baseline + only the
/// suggestion-perspective sentence appended.
const rpInitiatorVariantG = '''
let's roleplay a skit in japanese. real life like conversation, setting: {setting}. you are the {llm_role}, I am the {user_role}. {setting_description}. suggested_reply is what I say next as the {user_role}, in japanese — not your own line. you start.
''';

/// H — F + one concrete customer-voice example (asks, doesn't instruct).
const rpInitiatorVariantH = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role} in short spoken japanese and ask me something at the end. never reply for me. suggested_reply = my next line as the {user_role}, in japanese, e.g. a question or a short answer like 「おすすめは何ですか？」 — never your own line. you start now.
''';

/// I — F + concrete customer-voice TEMPLATES (no brackets → JSON-safe). The
/// model keeps writing its OWN voice into suggested_reply; giving it example
/// user-lines it can imitate shifts the perspective anchor.
const rpInitiatorVariantI = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role} in short natural spoken japanese and end with a question or prompt for me. never speak for me.
suggested_reply is what I say next as the {user_role}. it is my line to you: I ask about the {setting} or about your service, I request something, or I answer you — for example おすすめは何ですか or いくらですか or それにします. never write your own serving line as my suggestion.
you start now.
''';

/// J — I but insists the suggestion is a QUESTION I ask you (the strongest
/// directional constraint: bars the model's "asking about my taste" pattern).
const rpInitiatorVariantJ = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role} in short spoken japanese and ask me something at the end. never speak for me.
suggested_reply = a short japanese QUESTION that I ({user_role}) ask YOU the {llm_role} — about the {setting}, prices, options, or help — or a short answer I give you. it is never a question you ask me, never your own offer or recommendation.
you start now.
''';

/// K — answer-anchoring: the model must END its reply with a direct question,
/// so the natural "user line" (suggested_reply) becomes the ANSWER — the one
/// pattern that produced genuinely user-voice suggestions (round-5 J T2).
const rpInitiatorVariantK = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role}: 1-2 short sentences of natural spoken japanese ending with ONE direct question to me.
suggested_reply = the short japanese line I ({user_role}) answer with — what I say next to you, my own words. never your serving line, offer or question to me.
you start now.
''';

/// M — clean roleplay framing (Phase 9 successor to L). No JSON, no
/// suggested_reply, no field order — the flipped LLM-B call now owns
/// suggestions entirely. The initiator only governs SPEECH: stay in
/// role, speak Japanese, keep it short, end with a question/prompt so
/// the conversation flows. The model never writes the partner's line.
const rpInitiatorVariantM = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, I am the {user_role}. {setting_description}
Reply ONLY as the {llm_role} — never write any line for me, never quote me, no speaker names, no colons. Keep it 1-2 short natural spoken japanese sentences. End with a short question or prompt so the conversation keeps flowing. You never speak for me.
you start now.
''';

/// L — JSON field-order anchor (kept for QC history; superseded by M in
/// Phase 9 — the model no longer emits JSON, so field order is moot).
const rpInitiatorVariantL = '''
let's roleplay in japanese. setting: {setting}. you are the {llm_role}, i am the {user_role}. {setting_description}
reply only as {llm_role} in short natural spoken japanese.
In your JSON output, write the fields in THIS order: first "suggested_reply" — the short japanese line I ({user_role}) say next to you (my answer, my question to you, or my request about the {setting}); then "reply" — your own line to me. my line must never be your offering or your question to me.
you start now.
''';

/// Combined map for the QC harness (round 1 + round 2 candidates).
const rpInitiatorVariants2 = <String, String>{
  ...rpInitiatorVariants,
  'C2': rpInitiatorVariantC2,
  'F': rpInitiatorVariantF,
  'G': rpInitiatorVariantG,
  'H': rpInitiatorVariantH,
  'I': rpInitiatorVariantI,
  'J': rpInitiatorVariantJ,
  'K': rpInitiatorVariantK,
  'L': rpInitiatorVariantL,
  'M': rpInitiatorVariantM,
};

/// Active initiator template — Phase 9: clean framing (no JSON).
/// The flipped LLM-B call owns suggestions entirely, so the initiator
/// only governs SPEECH: stay in role, Japanese, short, end with a question.
const activeInitiatorTemplate = rpInitiatorVariantM;

/// Fills the 4 placeholders of an initiator template from a scenario.
String buildInitiatorFrom(String template, RpScenarioLike s) => template
    .replaceAll('{setting}', s.setting)
    .replaceAll('{llm_role}', s.llmRole)
    .replaceAll('{user_role}', s.userRole)
    .replaceAll('{setting_description}', s.settingDescription)
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAll(RegExp(r' ?\n ?'), '\n')
    .trim();