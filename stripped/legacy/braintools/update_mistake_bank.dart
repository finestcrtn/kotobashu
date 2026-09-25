import '../../debug/debug_log.dart';
import '../memory/mistake_bank.dart';
import 'brain_tool.dart';

/// Adds/merges mistakes into the app-owned `references/mistakes.md` bank (and
/// removes entries the user has resolved).
///
/// Side-effect tool: never needs a follow-up model call. The bank is what
/// LEARN (study) mode drills, so study-mode corrections should also be
/// recorded here.
class UpdateMistakeBankTool extends BrainTool {
  UpdateMistakeBankTool(this.bank);

  final MistakeBank bank;

  @override
  String get name => 'update_mistake_bank';

  @override
  String get description =>
      'Silently record mistakes into the study mistake bank. Call it in the same '
      'message as your reply when: the user made a notable mistake in study mode '
      "that isn't already banked (errors), or the user demonstrated that a banked "
      'mistake is now fixed (resolved). Each entry: "said" (their exact words), '
      '"should_say" (corrected phrase), "why" (one short reason), optional '
      '"topic". Keep entries short. Never mention the call.';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'errors': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'said': {'type': 'string', 'description': 'the user\'s exact words'},
                'should_say': {'type': 'string', 'description': 'the corrected phrase'},
                'why': {'type': 'string', 'description': 'one short reason'},
                'topic': {
                  'type': 'string',
                  'description': 'optional topic tag (e.g. "te-form")',
                },
              },
              'required': ['said', 'should_say'],
            },
          },
          'resolved': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'said': {'type': 'string'},
                'should_say': {'type': 'string'},
              },
              'required': ['said', 'should_say'],
            },
          },
        },
        'additionalProperties': false,
      };

  @override
  bool get waitForResult => false;

  @override
  Future<BrainToolResult> execute(Map<String, dynamic> arguments) async {
    final errors = _errors(arguments['errors']);
    final resolved = _resolved(arguments['resolved']);
    if (errors.isEmpty && resolved.isEmpty) {
      DebugLog.log('TOOL-WRITE', 'mistake bank: nothing to save');
      return const BrainToolResult(modelReply: 'Nothing to save.');
    }
    for (final e in errors) {
      bank.add(e);
    }
    var removedCount = 0;
    for (final r in resolved) {
      if (bank.resolve(r['said']!, r['should_say']!) != null) removedCount++;
    }
    await bank.save();
    DebugLog.log(
      'TOOL-WRITE',
      'mistake bank: +${errors.length} resolved=$removedCount '
      'total=${bank.entries.length}',
    );
    return const BrainToolResult(modelReply: 'Mistake bank updated.');
  }

  static List<MistakeEntry> _errors(Object? v) {
    if (v is! List) return const [];
    final out = <MistakeEntry>[];
    for (final e in v) {
      if (e is! Map) continue;
      final said = e['said'];
      final should = e['should_say'];
      if (said is! String || should is! String) continue;
      final why = e['why'];
      final topic = e['topic'];
      out.add(MistakeEntry(
        said: said.trim(),
        shouldSay: should.trim(),
        why: why is String ? why.trim() : '',
        topic: topic is String && topic.trim().isNotEmpty ? topic.trim() : null,
      ));
    }
    return out;
  }

  static List<Map<String, String>> _resolved(Object? v) {
    if (v is! List) return const [];
    final out = <Map<String, String>>[];
    for (final e in v) {
      if (e is! Map) continue;
      final said = e['said'];
      final should = e['should_say'];
      if (said is String && should is String) {
        out.add({'said': said.trim(), 'should_say': should.trim()});
      }
    }
    return out;
  }
}