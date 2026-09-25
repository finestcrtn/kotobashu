/// Stub — update mistake bank tool for future use.
import 'brain_tool.dart';
import '../memory/mistake_bank.dart';

class UpdateMistakeBankTool extends BrainTool {
  UpdateMistakeBankTool(MistakeBank bank);
  @override
  String get name => 'update_mistake_bank';
  @override
  Map<String, dynamic> get definition => {'type': 'function', 'function': {'name': 'update_mistake_bank', 'parameters': {}}};
  @override
  Future<BrainToolResult> execute(Map<String, dynamic> args) async =>
      const BrainToolResult(modelReply: '');
}
