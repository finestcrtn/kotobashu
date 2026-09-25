// Summarizes a roleplay_qc log into a compact, readable transcript: strips the
// KOTOBADBG debug noise and prints only the QC lines (config headers, per-turn
// USER/RAW/SPEECH/SUGG + flags, config averages, final ranking).
//
// Usage: dart run tool/qc_summarize.dart /tmp/opencode/rp_qc_round1.log
import 'dart:io';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/qc_summarize.dart <logfile>');
    exit(2);
  }
  final lines = File(args[0]).readAsLinesSync();
  for (final line in lines) {
    // Keep QC output lines; drop [KOTOBADBG …]-prefixed debug log lines.
    if (line.startsWith('[KOTOBADBG')) continue;
    if (line.trim().isEmpty) continue;
    stdout.writeln(line);
  }
}