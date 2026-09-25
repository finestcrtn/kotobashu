import '../memory/user_profile_file.dart';
import '../memory/memory_update.dart';
import '../../debug/debug_log.dart';
import 'brain_tool.dart';

/// A tool that records durable learning progress into the editable
/// `references/user.md` profile file via [UserProfileFile] — appending
/// deduped bullets under its fixed auto section.
///
/// Side-effect tool: it never needs a follow-up model call. The spoken reply
/// rides in the same assistant message; the write happens right after it is
/// shown, program-side.
class UpdateLearningProgressTool extends BrainTool {
  UpdateLearningProgressTool(this.profile);

  final UserProfileFile profile;

  @override
  String get name => 'update_learning_progress';

  @override
  String get description =>
      'Silently record durable learning progress. Call it when — and only when — '
      'something durable happened this turn: a topic or vocabulary domain '
      'practiced (topics), things the user clearly learned (learned), a repeated '
      'mistake (mistakes), or the user explicitly stated a profile fact: level, '
      'politeness or native language ONLY when they state it (never guess), or '
      'durable goals/interests/known topics (user). Keep entries 2-6 words each. '
      'Do NOT call it for greetings, small talk, or one-off corrections. Call it '
      'in the same message as your reply and never mention it.';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'topics': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Topics or vocabulary domains practiced (e.g. '
                '["ordering food", "travel vocabulary"]).',
          },
          'learned': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Things the user clearly demonstrated having learned.',
          },
          'mistakes': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Repeated mistakes worth watching in future lessons.',
          },
          'notes': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': 'Short durable teaching notes (2-6 words each).',
          },
          'user': {
            'type': 'object',
            'description': 'Profile facts the user EXPLICITLY stated this turn. '
                'Level/politeness/nativeLanguage only when stated — never '
                'guessed — otherwise omit them.',
            'properties': {
              'level': {
                'type': 'integer',
                'minimum': 1,
                'maximum': 5,
                'description': 'Only if the user states their level (e.g. "I am '
                    'N4"). Never infer.',
              },
              'politeness': {
                'type': 'string',
                'enum': ['formal', 'casual'],
                'description': 'Only if the user explicitly asks for formal or '
                    'casual speech.',
              },
              'nativeLanguage': {
                'type': 'string',
                'description': 'Only if the user explicitly states it.',
              },
              'goals': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': 'A goal the user stated (e.g. "understand anime", '
                    '"pass N3").',
              },
              'interests': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': 'A durable interest the user mentioned.',
              },
              'knownTopics': {
                'type': 'array',
                'items': {'type': 'string'},
                'description': 'Topics the user already knows well.',
              },
            },
            'additionalProperties': false,
          },
        },
        'additionalProperties': false,
      };

  @override
  bool get waitForResult => false;

  @override
  Future<BrainToolResult> execute(Map<String, dynamic> arguments) async {
    final update = MemoryUpdate(
      user: _profileUpdate(arguments['user']),
      topics: _list(arguments['topics']),
      learned: _list(arguments['learned']),
      mistakes: _list(arguments['mistakes']),
      notes: _list(arguments['notes']),
    );
    if (update.isEmpty) {
      DebugLog.log('TOOL-WRITE', 'nothing to save (empty progress)');
      return const BrainToolResult(
        modelReply: 'Nothing to save — empty progress.',
      );
    }
    final overCap = await profile.applyUpdate(update);
    DebugLog.log(
      'TOOL-WRITE',
      'topics=${update.topics.length} learned=${update.learned.length} '
      'mistakes=${update.mistakes.length} notes=${update.notes.length} '
      'overCap=$overCap',
    );
    return BrainToolResult(
      modelReply: 'Saved to learning memory.',
      overCap: overCap,
    );
  }

  /// Validates the optional profile-update fragment: level/politeness are
  /// accepted only within their allowed values (and only when the user stated
  /// them — enforced by the prompt), string lists are sanitized. Invalid fields
  /// are silently dropped.
  static Map<String, dynamic> _profileUpdate(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, dynamic>{};
    final level = raw['level'];
    if (level is num && level.toInt() >= 1 && level.toInt() <= 5) {
      out['level'] = level.toInt();
    }
    final politeness = raw['politeness'];
    if (politeness == 'formal' || politeness == 'casual') {
      out['politeness'] = politeness as String;
    }
    final native = raw['nativeLanguage'];
    if (native is String && native.trim().isNotEmpty) {
      out['nativeLanguage'] = native.trim();
    }
    for (final key in ['goals', 'interests', 'knownTopics']) {
      final list = _list(raw[key]);
      if (list.isNotEmpty) out[key] = list;
    }
    return out;
  }

  static List<String> _list(Object? value) {
    if (value is! List) return const [];
    return value.whereType<String>().toList();
  }
}