// Roleplay scenario data for the manual roleplay mode.
//
// The user clicks the "Roleplay" mode button (the ONLY way to activate it —
// there is no auto-detection), the app picks one scenario at random from
// `references/scenarios.jsonl` (seeded from [scenarioSeedJsonl] on first run,
// editable live, same pattern as master.md), and shows a pre-prepared intro.
// The user then either approves (start) or proposes their own scenario, which
// the app resolves with hidden 0-context LLM tool calls (see roleplay_tools.dart).
//
// A scenario is exactly 4 simple values that fit into the roleplay initiator
// user-message template:
//   setting, llm_role, user_role, setting_description
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'roleplay_initiators.dart';

/// One storable/restorable roleplay scenario.
class RpScenario implements RpScenarioLike {
  const RpScenario({
    required this.setting,
    required this.llmRole,
    required this.userRole,
    required this.settingDescription,
  });

  @override
  final String setting;
  @override
  final String llmRole;
  @override
  final String userRole;
  @override
  final String settingDescription;

  Map<String, dynamic> toJson() => {
        'setting': setting,
        'llm_role': llmRole,
        'user_role': userRole,
        'setting_description': settingDescription,
      };

  /// Null when any key is missing/empty — a malformed line is skipped.
  static RpScenario? tryParse(Object? v) {
    if (v is! Map) return null;
    final setting = v['setting'];
    final llmRole = v['llm_role'];
    final userRole = v['user_role'];
    final desc = v['setting_description'];
    if (setting is String && _isReal(setting) &&
        llmRole is String && _isReal(llmRole) &&
        userRole is String && _isReal(userRole) &&
        desc is String && _isReal(desc)) {
      return RpScenario(
        setting: setting.trim(),
        llmRole: llmRole.trim(),
        userRole: userRole.trim(),
        settingDescription: desc.trim(),
      );
    }
    return null;
  }

  /// Words a model emits when it has nothing to say, which must not be mistaken
  /// for content.
  ///
  /// These are not hypothetical: the extractor returned
  /// `{"setting":"undefined","llm_role":"undefined","user_role":"undefined",
  /// "setting_description":"no scenario provided"}` — a perfectly valid JSON
  /// object, every value a non-empty string, so it parsed. The roleplay then
  /// began with `scene: undefined`, the model had no scene, and it asked what to
  /// talk about instead. Worse, the `extracted ?? picked` fallback never ran,
  /// because `extracted` was not null — the garbage looked like a success.
  ///
  /// Rejecting it here means the caller falls back to the scenario the user
  /// actually approved, which is the recoverable direction.
  static const _placeholderWords = {
    'undefined', 'null', 'none', 'nil', 'nan', 'unknown', 'n/a', 'na',
    'nothing', 'empty', 'no scenario', 'not specified', 'not provided',
    'no scenario provided', 'unspecified', 'tbd', 'xxx', 'todo', 'placeholder',
    'example', 'test', '???', '-', '--', '.',
  };

  static bool _isReal(String? v) {
    if (v == null) return false;
    final t = v.trim().toLowerCase();
    if (t.isEmpty) return false;
    if (_placeholderWords.contains(t)) return false;
    // A value that is only punctuation is a placeholder in disguise.
    return t.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '')
        .trim()
        .isNotEmpty;
  }

  /// Whether [v] is usable content rather than a placeholder. Public because
  /// `RoleplayTools.parseScenarioJson` applies the same rule on its
  /// regex-fallback path, and one rule in one place is the whole point.
  static bool isRealValue(String? v) => _isReal(v);

  @override
  String toString() =>
      'RpScenario(setting: $setting, llm_role: $llmRole, user_role: $userRole)';
}

/// Seed list — 50 everyday scenarios a language learner could really encounter.
/// Written to `references/scenarios.jsonl` on first run; edit the file live.
const scenarioSeedJsonl = '''
{"setting":"cafe","llm_role":"barista","user_role":"customer","setting_description":"a customer just walked in and is looking at the menu"}
{"setting":"restaurant","llm_role":"waiter","user_role":"guest","setting_description":"a guest sits down at a table"}
{"setting":"airport check-in","llm_role":"airline agent","user_role":"passenger","setting_description":"a passenger arrives at the check-in counter"}
{"setting":"train station","llm_role":"station staff","user_role":"traveler","setting_description":"a traveler asks for help at the ticket office"}
{"setting":"hotel front desk","llm_role":"receptionist","user_role":"guest","setting_description":"a guest comes to the front desk to check in"}
{"setting":"pharmacy","llm_role":"pharmacist","user_role":"customer","setting_description":"a customer asks about medicine"}
{"setting":"supermarket","llm_role":"cashier","user_role":"shopper","setting_description":"a shopper brings groceries to the register"}
{"setting":"bank","llm_role":"bank teller","user_role":"customer","setting_description":"a customer goes to the counter"}
{"setting":"doctor's office","llm_role":"doctor","user_role":"patient","setting_description":"a patient comes in for an appointment"}
{"setting":"job interview","llm_role":"interviewer","user_role":"candidate","setting_description":"a candidate walks into the interview room"}
{"setting":"taxi","llm_role":"taxi driver","user_role":"passenger","setting_description":"a passenger gets into the taxi"}
{"setting":"bookstore","llm_role":"bookseller","user_role":"customer","setting_description":"a customer browses the shelves"}
{"setting":"library","llm_role":"librarian","user_role":"visitor","setting_description":"a visitor asks for help finding a book"}
{"setting":"post office","llm_role":"postal clerk","user_role":"customer","setting_description":"a customer needs to send a package"}
{"setting":"gym","llm_role":"personal trainer","user_role":"new member","setting_description":"a new member arrives for their first session"}
{"setting":"barbershop","llm_role":"barber","user_role":"client","setting_description":"a client comes in for a haircut"}
{"setting":"clothing store","llm_role":"sales assistant","user_role":"shopper","setting_description":"a shopper asks about sizes"}
{"setting":"electronics store","llm_role":"salesperson","user_role":"customer","setting_description":"a customer wants to buy a phone"}
{"setting":"art museum","llm_role":"museum guide","user_role":"visitor","setting_description":"a visitor stops in front of a painting"}
{"setting":"city park","llm_role":"jogger","user_role":"stranger","setting_description":"two strangers end up walking the same path"}
{"setting":"city bus","llm_role":"bus driver","user_role":"passenger","setting_description":"a passenger asks whether the bus goes downtown"}
{"setting":"apartment viewing","llm_role":"landlord","user_role":"prospective tenant","setting_description":"a prospective tenant visits the apartment"}
{"setting":"city street","llm_role":"local passerby","user_role":"lost tourist","setting_description":"a lost tourist stops you on the street"}
{"setting":"apartment door","llm_role":"delivery courier","user_role":"resident","setting_description":"a courier knocks on the door with a package"}
{"setting":"office","llm_role":"coworker","user_role":"new colleague","setting_description":"a new colleague introduces themselves"}
{"setting":"classroom","llm_role":"teacher","user_role":"student","setting_description":"a student comes to class early"}
{"setting":"open-air market","llm_role":"market vendor","user_role":"customer","setting_description":"a customer stops at the fruit stall"}
{"setting":"bakery","llm_role":"baker","user_role":"customer","setting_description":"a customer wants bread for a party"}
{"setting":"flower shop","llm_role":"florist","user_role":"customer","setting_description":"a customer wants to order a bouquet"}
{"setting":"pet shop","llm_role":"shopkeeper","user_role":"customer","setting_description":"a customer asks about adopting a puppy"}
{"setting":"shoe store","llm_role":"sales assistant","user_role":"customer","setting_description":"a customer asks for running shoes"}
{"setting":"furniture store","llm_role":"furniture consultant","user_role":"customer","setting_description":"a customer is choosing a sofa"}
{"setting":"car repair shop","llm_role":"mechanic","user_role":"car owner","setting_description":"a car owner picks up their car"}
{"setting":"dry cleaner","llm_role":"attendant","user_role":"customer","setting_description":"a customer brings in a suit"}
{"setting":"phone store","llm_role":"salesperson","user_role":"customer","setting_description":"a customer wants to switch phone plans"}
{"setting":"travel agency","llm_role":"travel agent","user_role":"customer","setting_description":"a customer plans a summer trip"}
{"setting":"movie theater","llm_role":"ticket seller","user_role":"moviegoer","setting_description":"a moviegoer asks about showtimes"}
{"setting":"concert hall","llm_role":"usher","user_role":"attendee","setting_description":"an attendee looks for their seat"}
{"setting":"yoga class","llm_role":"instructor","user_role":"beginner","setting_description":"a beginner shows up to their first class"}
{"setting":"language school","llm_role":"receptionist","user_role":"new student","setting_description":"a new student registers for a course"}
{"setting":"police station","llm_role":"police officer","user_role":"visitor","setting_description":"a visitor reports a lost wallet"}
{"setting":"hospital reception","llm_role":"nurse","user_role":"patient","setting_description":"a patient checks in at reception"}
{"setting":"dentist clinic","llm_role":"dentist","user_role":"patient","setting_description":"a patient sits down in the chair"}
{"setting":"optician","llm_role":"optician","user_role":"customer","setting_description":"a customer asks for new glasses"}
{"setting":"ice cream stand","llm_role":"vendor","user_role":"customer","setting_description":"a customer wants to taste the flavors"}
{"setting":"stadium gate","llm_role":"ticket seller","user_role":"fan","setting_description":"a fan arrives right before kickoff"}
{"setting":"hotel lobby","llm_role":"concierge","user_role":"guest","setting_description":"a guest asks for sightseeing tips"}
{"setting":"shopping mall","llm_role":"security guard","user_role":"visitor","setting_description":"a visitor asks where the restrooms are"}
{"setting":"subway platform","llm_role":"station attendant","user_role":"commuter","setting_description":"a commuter checks which line to take"}
{"setting":"home","llm_role":"plumber","user_role":"homeowner","setting_description":"a homeowner shows the plumber a leaking pipe"}
''';

/// Loads (seeding on first run) the scenario pool from
/// `<refsDir>/scenarios.jsonl`. Malformed lines are skipped.
Future<List<RpScenario>> loadScenarios(String refsDir,
    {bool seedIfMissing = true, String? seed}) async {
  try {
    final file = File('$refsDir/scenarios.jsonl');
    // Same rule as `loadTopics`: a BLANK seed writes nothing rather than an
    // empty file, so a pack with no scenarios shows an empty picker instead of
    // a pool of another language's.
    final text = (seed ?? scenarioSeedJsonl).trimLeft();
    if (!await file.exists() && seedIfMissing && text.trim().isNotEmpty) {
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
    if (!await file.exists()) return const [];
    final out = <RpScenario>[];
    final lines = await file.readAsLines();
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      try {
        final parsed = RpScenario.tryParse(jsonDecode(line));
        if (parsed != null) out.add(parsed);
      } catch (_) {}
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Random pick from the pool (any non-empty list).
RpScenario pickRandom(List<RpScenario> pool, [Random? rng]) {
  final r = rng ?? Random();
  return pool[r.nextInt(pool.length)];
}

/// The pre-prepared automated intro shown after the user picks Roleplay — NO
/// LLM involved. Proposes the picked scenario and invites approval or a
/// replacement setting.
///
/// Display-only text: the scenario, not this sentence, is what decides the
/// roleplay, and the model never sees it during the live flow (it is not
/// recorded in the brain's history). It is spoken by TTS and kept in the
/// transcript, so it is also what a later reload of the session replays as that
/// assistant turn — which is why it reads as a sentence rather than as a
/// fragment.
///
/// The template is passed in by the caller, which has already read it from the
/// pack's `roleplay.json`. The app loads it at boot; the QC harness passes the
/// shipped one. Neither this function nor [buildInitiator] touches the disk, so
/// they stay synchronous and unit-testable.
String buildIntro(RpScenario s, {String? template}) =>
    renderRoleplayIntro(
        template ??
            "Let's role-play in a {setting}. I'm the {llm_role}, you're the "
                '{user_role}. Does that work, or would you rather choose a '
                'different setting?',
        s);

/// Fills a pack's roleplay-intro [template] for [s].
///
/// The template is per language pair, so the sentence is assembled from placeholders
/// rather than written out here. The shipped template renders byte-identically to
/// the string this used to be, which `test/lang/language_pack_test.dart` asserts
/// against the literal — a template refactor is exactly the kind of change that
/// looks safe and silently changes what TTS says.
String renderRoleplayIntro(String template, RpScenario s) => template
    .replaceAll('{setting}', s.setting)
    .replaceAll('{llm_role}', s.llmRole)
    .replaceAll('{user_role}', s.userRole);

/// The roleplay initiator "user message": the app writes it as a user turn so
/// the real (master-prompt) session sees one clear instruction — mirroring the
/// direct message that works reliably ("let's roleplay … you are …, I am …").
/// This is the FIRST real message in the session. It is filled from
/// [activeInitiatorTemplate] (measured iteratively by `tool/roleplay_qc.dart`).
///
/// As with [buildIntro], [template] comes from `roleplay.json` and is passed in.
/// This is the FIRST real message of the roleplay and the one thing that tells
/// the model which language to speak, so a pack that cannot change it is a pack
/// that cannot change the language.
String buildInitiator(RpScenario s, {String? template}) =>
    buildInitiatorFrom(template ?? activeInitiatorTemplate, s);