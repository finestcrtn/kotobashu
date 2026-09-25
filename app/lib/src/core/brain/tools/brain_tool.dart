/// Stub — brain tool interface for future use.
abstract class BrainTool {
  String get name;
  Map<String, dynamic> get definition;
  bool get waitForResult => false;
  Future<BrainToolResult> execute(Map<String, dynamic> args);
}

class BrainToolResult {
  const BrainToolResult({required this.modelReply, this.overCap = false});
  final String modelReply;
  final bool overCap;
}
