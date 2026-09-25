import 'package:kotoba/src/core/brain/output/json_reply.dart';
void main() {
  final tests = [
    ('ありがとうございます！', 'roleplay'),
    ('Hello! こんにちは', 'free'),
    ('The barista smiles. 「かしこまりました！」', 'roleplay'),
    ('コーヒー、ください。', 'roleplay'),
  ];
  for (final t in tests) {
    final err = validateLanguage(t.$1, t.$2);
    print('${err == null ? "PASS" : "FAIL: $err"} | ${t.$1}');
  }
}
