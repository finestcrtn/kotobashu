// App-side word diff for the corrections tool (Phase 13) — git-style.
//
// Compares the user's original line with the tool's corrected line and emits
// an ordered segment list: [same] runs render normally, [del] runs render
// struck-through red (the wrong parts), [ins] runs render injected green
// (the corrected parts). Pure Dart, no Flutter imports (UI-agnostic +
// unit-testable).
//
// Algorithm: character-level LCS (over runes, so astral chars stay intact)
// with adjacent same-op runs merged. Char-level is deliberate: Japanese has
// no spaces, so word tokenizers either need a morphological analyzer or
// mangle kana/kanji boundaries — LCS gives minimal minimal edits
// (を→が = del[を]+ins[が], 見ますた→見ました = del[す]+ins[し]) and degrades
// gracefully on Latin text. Messages are short (<1k chars), so O(n·m) is
// trivially fast.
library;

enum DiffOp { same, del, ins }

class DiffSeg {
  const DiffSeg(this.op, this.text);
  final DiffOp op;
  final String text;

  @override
  String toString() => '${op.name}:«$text»';
}

/// True when a diff actually shows a rewrite: at least one removed span AND
/// at least one inserted span. A run of [same] spans only means the two texts
/// are equal — the card cannot draw a correction from that. Shared by the card
/// and the caller so "is this verdict displayable?" has one definition.
bool hasCorrectionDiff(List<DiffSeg> segs) =>
    segs.any((s) => s.op == DiffOp.del) &&
    segs.any((s) => s.op == DiffOp.ins);

/// Diffs [a] (original) into [b] (corrected). Forward order; substitutions
/// come out as del-then-ins (git word-diff style). Adjacent same-op runs are
/// merged, so rendering is one span per run.
List<DiffSeg> diffWords(String a, String b) {
  final ar = a.runes.toList();
  final br = b.runes.toList();
  final n = ar.length;
  final m = br.length;
  if (n == 0 && m == 0) return const [];
  // LCS table over runes.
  final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = 1; i <= n; i++) {
    for (var j = 1; j <= m; j++) {
      dp[i][j] = ar[i - 1] == br[j - 1]
          ? dp[i - 1][j - 1] + 1
          : (dp[i - 1][j] >= dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1]);
    }
  }
  // Backtrack (emits reversed); tie prefers ins so forward order is del,ins.
  final rev = <DiffSeg>[];
  var i = n;
  var j = m;
  while (i > 0 || j > 0) {
    if (i > 0 && j > 0 && ar[i - 1] == br[j - 1]) {
      rev.add(DiffSeg(DiffOp.same, String.fromCharCode(ar[i - 1])));
      i--;
      j--;
    } else if (j > 0 && (i == 0 || dp[i][j - 1] >= dp[i - 1][j])) {
      rev.add(DiffSeg(DiffOp.ins, String.fromCharCode(br[j - 1])));
      j--;
    } else {
      rev.add(DiffSeg(DiffOp.del, String.fromCharCode(ar[i - 1])));
      i--;
    }
  }
  // Merge adjacent same-op runs into single spans.
  final out = <DiffSeg>[];
  for (final s in rev.reversed) {
    if (out.isNotEmpty && out.last.op == s.op) {
      out[out.length - 1] = DiffSeg(s.op, out.last.text + s.text);
    } else {
      out.add(s);
    }
  }
  return out;
}
