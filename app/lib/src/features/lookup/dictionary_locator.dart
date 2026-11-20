// Where a pair's dictionary lives, and which one to use.
//
// This exists as its own file because the answer is a CONTRACT with the user —
// "put a dictionary in your pair's folder and it is used" — and a contract that
// lives inside a private method of a widget cannot be tested. The folder layout,
// the precedence between a shipped and a personal dictionary, and the staleness
// rule are all decided here, where a test can reach them. Whether a pair uses
// this local path at all is the caller's job (it reads the pack's LookupBackend);
// this file only picks a dictionary file when there is one.
//
// The layout is the same for shipped and discovered pairs, deliberately:
//
//     references/<pack id>/dictionaries/*        the learner's own
//     assets/packs/<pack id>/dictionaries/*       shipped with a pack
//     <support>/dictionaries/<pack id>/*.db       built from whichever wins
//
// A discovered pair IS the folder `references/<target>-<native>/`, so the folder a
// user already edits for prompts is the folder the dictionary goes in. Nothing
// about a custom pair needs registering anywhere: there is no per-language code to
// skip, and the dictionary is found the same way a shipped one is.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The folder a learner drops their own dictionaries into for [packId].
Directory userDictionaryDir(Directory referencesRoot, String packId) =>
    Directory(p.join(referencesRoot.path, packId, 'dictionaries'));

/// Where the database built from that pack's dictionary is kept.
Directory databaseDir(Directory supportDir, String packId) =>
    Directory(p.join(supportDir.path, 'dictionaries', packId));

/// The asset folder a shipped pack's dictionaries come from.
String bundledAssetPrefix(String packId) => 'assets/packs/$packId/dictionaries';

/// What the locator decided, and why — logged so a missing dictionary is
/// diagnosable from the log rather than guessed at.
class DictionaryPlan {
  const DictionaryPlan({
    required this.packId,
    this.filePath,
    this.source = DictionarySource.none,
    this.candidates = const <String>[],
    this.rebuild = false,
    this.reason,
  });

  final String packId;

  /// The Yomitan archive to import, or null when the pair has no local
  /// dictionary. For those pairs the caller may use the translation backend.
  final String? filePath;

  final DictionarySource source;

  /// Every dictionary file found, so a user who dropped two learns which one won
  /// instead of wondering why the other is ignored.
  final List<String> candidates;

  /// True when the database on disk is older than the archive and must be rebuilt.
  final bool rebuild;

  /// Why this plan, in one line. Always set when there is no dictionary.
  final String? reason;

  bool get hasDictionary => filePath != null;
}

enum DictionarySource { user, bundled, none }

/// Chooses the dictionary file for [packId].
///
/// [userFiles] and [bundledFiles] are gathered by the caller, which owns the IO
/// and filters by file extension; this decides. A learner's own
/// dictionary wins over a shipped one, so a pack can be corrected without
/// touching the install, and the first by filename wins within a folder, which
/// is stable rather than filesystem-order dependent.
DictionaryPlan planDictionary({
  required String packId,
  required List<String> userFiles,
  required List<String> bundledFiles,
  DatabaseDir? db,
}) {
  final user = _sorted(userFiles);
  final bundled = _sorted(bundledFiles);

  if (user.isEmpty && bundled.isEmpty) {
    return DictionaryPlan(
      packId: packId,
      reason: 'no dictionary for pair $packId — lookup disabled',
    );
  }

  final chosen = user.isNotEmpty ? user.first : bundled.first;
  final source = user.isNotEmpty
      ? DictionarySource.user
      : DictionarySource.bundled;

  // A replaced archive with the SAME filename must not keep serving the old
  // database. That is not hypothetical: "drop a zip in the folder" is the whole
  // workflow, so replacing one is what a user does when a dictionary is updated,
  // and the name almost always stays the same. Comparing the database against the
  // archive is the only way to notice.
  var rebuild = false;
  if (db != null && db.existsSync()) {
    final archive = File(chosen);
    if (archive.existsSync() &&
        db.lastModifiedSync().isBefore(archive.lastModifiedSync())) {
      rebuild = true;
    }
  } else if (db != null) {
    rebuild = true;
  }

  return DictionaryPlan(
    packId: packId,
    filePath: chosen,
    source: source,
    candidates: [...user, ...bundled],
    rebuild: rebuild,
    reason: user.length + bundled.length > 1
        ? 'several dictionaries present; using $chosen '
              '(${user.length + bundled.length} found)'
        : null,
  );
}

/// Lets a plan's `DatabaseDir` be passed as anything file-like, so tests can hand
/// in a temporary path instead of the real support directory.
typedef DatabaseDir = File;

List<String> _sorted(List<String> paths) {
  // Sort by basename, not full path: a full path includes directory separators,
  // and on Windows those are backslashes (ASCII 92) which sort differently
  // from forward slashes (ASCII 47). Two paths in the same directory with
  // different separators would sort by separator, not by filename — which is
  // how "a-first.zip" ended up after "b-second.zip" on Windows.
  final out = [...paths]
    ..sort((a, b) {
      final na = a.split(RegExp(r'[/\\]')).last;
      final nb = b.split(RegExp(r'[/\\]')).last;
      return na.compareTo(nb);
    });
  return out;
}
