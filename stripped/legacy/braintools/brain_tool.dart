/// The result of executing a [BrainTool]: the string the model sees as the
/// `role: tool` content, plus any flags the app needs to react to (e.g. a
/// memory file that outgrew its cap and must be AI-compacted).
class BrainToolResult {
  const BrainToolResult({
    required this.modelReply,
    this.overCap = false,
  });

  /// The text handed back to the model as this tool's result.
  final String modelReply;

  /// True when a memory write pushed the user profile file over its cap, so
  /// the caller can schedule compaction.
  final bool overCap;
}

/// One swappable, additive capability the model may call during a turn.
///
/// Tools are the only channel through which the model reaches app data. New
/// tools (dictionary lookups, flashcards, ...) are added by implementing this
/// interface and registering the instance in the `Brain`'s tool list — nothing
/// else in the app needs to change.
abstract class BrainTool {
  /// Function name the model uses to call this tool (`tools[].function.name`).
  String get name;

  /// What the tool does, in one sentence, for the model's benefit.
  String get description;

  /// Full JSON-Schema for the arguments (`tools[].function.parameters`).
  Map<String, dynamic> get parameters;

  /// True when the model needs this tool's result to keep going (an info read —
  /// the turn loops back). False for silent side-effects (a save — the reply
  /// text is final and the write happens without a follow-up).
  bool get waitForResult;

  /// The OpenAI `tools` entry for this tool.
  Map<String, dynamic> get definition => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parameters,
        },
      };

  /// Executes the tool with parsed JSON [arguments].
  Future<BrainToolResult> execute(Map<String, dynamic> arguments);
}