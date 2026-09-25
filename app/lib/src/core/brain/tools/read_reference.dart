/// Stub — read reference tool for future use.
import 'brain_tool.dart';

class ReadReferenceTool extends BrainTool {
  ReadReferenceTool(String refsDir);
  @override
  String get name => 'read_reference';
  @override
  Map<String, dynamic> get definition => {'type': 'function', 'function': {'name': 'read_reference', 'parameters': {}}};
  @override
  Future<BrainToolResult> execute(Map<String, dynamic> args) async =>
      const BrainToolResult(modelReply: '');
}
