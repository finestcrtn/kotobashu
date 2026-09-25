/// Tiny heuristic: is this user message a greeting / "no topic" opener — the
/// kind of message that should make the app take the initiative and open a
/// roleplay scene? Small and refusable: never blocks a real sentence.
bool looksLikeGreeting(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return false;

  final short = t.length <= 14;
  if (!short) return false;

  final greet = RegExp(
    r'^(おはよう|こんにちは|こんばんは|やあ|やぁ|hello|hi|hey|yo|hola)?[\s!?。]*$',
  ).hasMatch(t);
  if (greet && t.isNotEmpty) return true;

  const openers = [
    '勉強', '学習', '練習', '話す', 'start', 'learn', 'talk', 'practice',
    'anythin', 'なんでも',
  ];
  return openers.any(t.contains);
}

/// Did the user say "yes" to a proposed next scene? (Short, accepts lists.)
bool looksLikeAcceptance(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return false;
  if (t.length > 20) return false;
  const yes = ['はい', 'うん', 'いいね', 'やろう', 'いいよ', 'like', 'ok', 'yes', 'yep',
      'yeah', 'sure', 'let\'s', 'lets', 'go'];
  return yes.any(t.contains);
}

/// Did the user clearly decline the proposal?
bool looksLikeRejection(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty) return false;
  if (t.length > 20) return false;
  const no = ['ない', 'いや', 'やめ', 'no', 'nope', 'nah', '不同'];
  return no.any(t.contains);
}