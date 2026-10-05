import 'dart:io';

import 'package:path/path.dart' as p;

/// One local GGUF the app can run.
///
/// This is deliberately the smallest record that can be useful. It knows what
/// the file is called, how big it is, and what it is like to talk to — and
/// nothing about where it lives, which is [resolve]'s job.
///
/// **Why size and blurb are on the record and not in the UI.** The later
/// onboarding stage has to show a recommendation *and* let the user pick a
/// smaller one before anything is downloaded, and it has to say what the
/// trade-off is. That text has to come from one place or the settings list and
/// the onboarding screen will disagree, and the user will be shown two
/// different claims about the same model.
///
/// Phase 26d adds `repo`, `commit` and `sha256` to this same record rather than
/// introducing a second catalogue. There is exactly one description of a model
/// in this codebase.
class LocalModel {
  const LocalModel({
    required this.id,
    required this.fileName,
    required this.displayName,
    required this.sizeBytes,
    required this.blurb,
  });

  /// Stable identity, written to `config.json`. Never the file name: the file
  /// name is an upstream artefact that gets renamed between quantisations, and
  /// a selection that breaks when someone re-uploads a file is a selection the
  /// user cannot trust.
  final String id;

  final String fileName;
  final String displayName;
  final int sizeBytes;

  /// One line, in the user's own terms: what this costs and what it buys.
  /// Written for someone choosing between models, not for a model card.
  final String blurb;

  /// e.g. `4.87 GB`. Decimal GB, because that is how model sizes are quoted
  /// everywhere a user will have seen one — HF, Ollama, LM Studio.
  String get sizeLabel {
    final gb = sizeBytes / 1000000000;
    if (gb >= 1) return '${gb.toStringAsFixed(2)} GB';
    return '${(sizeBytes / 1000000).toStringAsFixed(0)} MB';
  }

  @override
  String toString() => 'LocalModel($id, $fileName)';
}

/// The models the app offers, best-quality first.
///
/// Three models, ordered largest-and-best to smallest-and-fastest, because that
/// is the order the trade-off actually runs in: every step down is less disk,
/// faster replies, and a weaker model. A list in that order lets the UI say
/// "smaller, faster, dumber" without hardcoding a direction.
class LocalModelCatalog {
  const LocalModelCatalog._();

  static const gemmaE4B = LocalModel(
    id: 'gemma-4-e4b',
    fileName: 'gemma-4-E4B-it-QUASAR-Q4_0.gguf',
    displayName: 'Gemma 4 E4B',
    sizeBytes: 5234075552,
    blurb: 'Best quality. Largest download and slowest on CPU.',
  );

  static const gemmaE2B = LocalModel(
    id: 'gemma-4-e2b',
    fileName: 'google_gemma-4-E2B-it-Q4_K_M.gguf',
    displayName: 'Gemma 4 E2B',
    sizeBytes: 3462680032,
    blurb: 'Middle ground. Noticeably smaller, slightly less steady.',
  );

  static const lfmSmall = LocalModel(
    id: 'lfm2.5-1.2b',
    fileName: 'LFM2.5-1.2B-Instruct-Q4_K_M.gguf',
    displayName: 'LFM2.5 1.2B',
    sizeBytes: 730895168,
    blurb: 'Smallest by far. Fastest replies, weakest at holding a roleplay.',
  );

  static const List<LocalModel> all = [gemmaE4B, gemmaE2B, lfmSmall];

  /// The model used when `config.json` names none, or names one that no longer
  /// exists in the catalogue. Gemma E4B, because that is what the hardcoded
  /// constant pointed at — so an unset selection behaves exactly as it did
  /// before this feature, and the default is a decision rather than a leftover.
  static const LocalModel fallback = gemmaE4B;

  static LocalModel? byId(String? id) {
    if (id == null) return null;
    for (final m in all) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// [byId] with the guarantee that something comes back. An unknown id falls
  /// back rather than throwing, because a stale `config.json` must never be the
  /// reason the app will not start.
  static LocalModel resolveId(String? id) => byId(id) ?? fallback;

  /// Directories searched for a GGUF, in priority order.
  ///
  /// `KOTOBA_MODELS_DIR` first so development can point somewhere else without
  /// a rebuild — this is what replaces the deleted hardcoded constant. The
  /// remaining entries are the conventional places a model is found, including
  /// the app's own support directory, which is where Phase 26d will download
  /// to. Today only the first is used on this machine, and that is the point:
  /// selection and location are separate questions and this is the answer to the
  /// second one.
  static List<String> searchDirs() {
    final dirs = <String>[];
    final override = Platform.environment['KOTOBA_MODELS_DIR'];
    if (override != null && override.trim().isNotEmpty) {
      dirs.addAll(override.split(':').map((e) => e.trim()).where((e) => e.isNotEmpty));
    }
    dirs.add(p.join(_home(), '.local', 'share', 'kotoba-models'));
    return dirs;
  }

  static String _home() {
    final h = Platform.environment['HOME'];
    if (h != null && h.isNotEmpty) return h;
    final up = Platform.environment['USERPROFILE'];
    return (up != null && up.isNotEmpty) ? up : '.';
  }

  /// Absolute path of [model]'s file, or null when it is not on disk.
  static String? locate(LocalModel model) => locateIn(searchDirs(), model);

  /// [locate] against an explicit directory list.
  ///
  /// Split out so resolution is testable without mutating the process
  /// environment — `KOTOBA_MODELS_DIR` cannot be set from inside a Dart test,
  /// so an earlier version of this had to assert against whatever happened to be
  /// on the developer's machine. It "passed" by finding a real 4.9 GB model and
  /// then asserted the wrong length, which is how a resolution test ends up
  /// testing nothing.
  static String? locateIn(List<String> dirs, LocalModel model) {
    for (final dir in dirs) {
      final f = File(p.join(dir, model.fileName));
      try {
        // Zero-length counts as missing: a truncated copy left by an interrupted
        // download is worse than no file, because it IS a file, and llama-server
        // would load it and fail obscurely.
        if (f.existsSync() && f.lengthSync() > 0) return f.path;
      } catch (_) {
        // Unreadable directory (permissions, a stale mount): treat as absent
        // and keep looking. One bad directory must not hide a good one later.
      }
    }
    return null;
  }

  /// True when the file is present and non-empty.
  static bool isAvailable(LocalModel model) => locate(model) != null;

  /// Every directory searched, for an error message that tells the user where
  /// the app looked. "Model not found" without the paths is unactionable.
  static List<String> searchedPaths() => searchDirs();
}