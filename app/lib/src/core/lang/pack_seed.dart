// Optional per-pack seed files that are not part of LanguagePack.files.
//
// translation_seed.json is the only one today. A shipped pair reads it from
// its bundled assets; a user-created pair reads the SAME filename from its own
// folder in references/. Without the second half a custom API pair could never
// ship curated answers for function words, which is the one thing the Google
// endpoint is worst at — so it could not reach the level of a built-in pair
// by files alone.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../debug/debug_log.dart';
import 'language_pack.dart';

/// Reads [file] for [pack], from the bundle for a shipped pack and from the
/// pack's own folder for a discovered one. Returns null for absent, empty or
/// unreadable files; callers already treat null as "no seed available".
Future<String?> readPackSeed({
  required LanguagePack pack,
  required String file,
  required String refsDir,
  Future<String?> Function(String file)? bundle,
}) async {
  if (bundle != null) {
    try {
      final raw = await bundle(file);
      if (raw != null && raw.trim().isNotEmpty) return raw;
    } catch (e) {
      DebugLog.log('LANGPACK', 'bundled ${pack.id}/$file unreadable ($e)');
    }
  }
  // A shipped pack has no folder copy to fall back to: its text lives in the
  // bundle or in Dart, and looking in references/ would pick up a stale file
  // from an older build.
  if (pack.shipped) return null;
  try {
    final f = File(p.join(refsDir, pack.id, file));
    if (!await f.exists()) return null;
    final raw = await f.readAsString();
    return raw.trim().isEmpty ? null : raw;
  } catch (e) {
    DebugLog.log('LANGPACK', '${pack.id}/$file unreadable ($e)');
    return null;
  }
}
