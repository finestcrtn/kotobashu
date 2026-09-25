import 'dart:io';
void main() async {
  final refs = Platform.environment['HOME']! + '/.local/share/com.kotoba.kotoba/references';
  final master = await File('$refs/master.md').readAsString();
  final roleplay = await File('$refs/modes/roleplay.md').readAsString();
  print('master: ${master.length} chars');
  print('roleplay: ${roleplay.length} chars');
  print('total static: ${master.length + roleplay.length} chars');
}
