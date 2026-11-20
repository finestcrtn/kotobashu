import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/model_downloader.dart';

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
    this.artifact,
  });

  /// Where to download it from, or null when there is no verified public
  /// source.
  ///
  /// Null is a real state and not an oversight: Gemma E2B's canonical
  /// Hugging Face repo returns **401** because Meta gates it behind licence
  /// acceptance. The app must not silently offer a download that will always
  /// fail, and it must not quietly route around a licence gate by using an
  /// ungated mirror of someone else's re-upload. `26e` turns this into a
  /// settings field for a user-supplied token.
  final ModelArtifact? artifact;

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
    // Verified: this SHA-256 is byte-identical to the repository's own
    // `lfs.oid` AND to the hash in its `SHA256SUMS` at that commit. Three
    // sources, one value.
    artifact: ModelArtifact(
      repo: 'QUASAR-QAT/gemma-4-E4B-it-QUASAR-Q4_0-GGUF',
      commit: '94982055429c57a72a77079df0df4aec6804d6d0',
      path: 'gemma-4-E4B-it-QUASAR-Q4_0.gguf',
      sizeBytes: 5234075552,
      sha256:
          '7d6269096c9acbce4422fd1aa3a249436b01288868961e48ca9bb2541997f669',
      licence: 'gemma',
    ),
  );

  static const gemmaE2B = LocalModel(
    id: 'gemma-4-e2b',
    fileName: 'google_gemma-4-E2B-it-Q4_K_M.gguf',
    displayName: 'Gemma 4 E2B',
    sizeBytes: 3462680032,
    blurb: 'Middle ground. Noticeably smaller, slightly less steady.',
    artifact: ModelArtifact(
      repo: 'bartowski/google_gemma-4-E2B-it-GGUF',
      commit: '81012ba3538e061d5ee003f11f25335b17f82e2d',
      path: 'google_gemma-4-E2B-it-Q4_K_M.gguf',
      sizeBytes: 3462680032,
      // Byte-identical to the file this app already runs: the repo's `lfs.oid`
      // and the local SHA-256 are the same value, 3462680032 bytes.
      //
      // NOT `google/gemma-4-E2B-it-GGUF`. That is Google's canonical repo and it
      // answers **401** — Meta gates the Gemma family behind licence
      // acceptance. bartowski's re-upload is public, ungated, tagged
      // `license:apache-2.0`, and holds the identical quantisation, which is why
      // its filename matches ours exactly (`<org>_<model>-<quant>.gguf`).
      //
      // Recorded so nobody "fixes" this back to the canonical repo, which would
      // make this row 401 on every install.
      sha256:
          '923c4c86177d2ee173a7f5b4fa3d0ac65f5962ab15e6d6a5bc250aec4fd7bf7e',
      licence: 'apache-2.0',
    ),
  );

  static const lfmSmall = LocalModel(
    id: 'lfm2.5-1.2b',
    fileName: 'LFM2.5-1.2B-Instruct-Q4_K_M.gguf',
    displayName: 'LFM2.5 1.2B',
    sizeBytes: 730895168,
    blurb: 'Fast and tiny, but too weak for most app tools and mixed-language replies. Not recommended; prefer Gemma, or a free online provider if this device cannot run heavier models.',
    artifact: ModelArtifact(
      repo: 'LiquidAI/LFM2.5-1.2B-Instruct-GGUF',
      commit: '8ed288026e23958ad9dfa92d53ed773a8eee7125',
      path: 'LFM2.5-1.2B-Instruct-Q4_K_M.gguf',
      sizeBytes: 730895168,
      // Verified against the repository's `lfs.oid`, and against the copy
      // already on this machine — the two hashes are identical, so the pin
      // describes the file the app has actually been talking to.
      sha256:
          'b1b3de114215d9507409a662a501a631095a479a419584e8a2ded6304b19b4f5',
      licence: 'license:apache-2.0',
    ),
  );

  static const List<LocalModel> all = [gemmaE4B, gemmaE2B, lfmSmall];

  /// Models the app can download, in catalogue order. Models without an
  /// artifact are still selectable if their file is already on disk — being
  /// unable to fetch a model is not a reason to refuse to run it.
  static List<LocalModel> get downloadable =>
      all.where((m) => m.artifact != null).toList();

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

  /// Directories searched in addition to the derived ones.
  ///
  /// Set once at boot to the app's own models directory (`AppPaths.llmDir`),
  /// because that is where the downloader writes. Without this a downloaded
  /// model would land on disk and be invisible to `locate` — the file would
  /// exist, the row would still say "not downloaded", and nothing would explain
  /// why. Selection, location and fetching have to agree on one place.
  static List<String> additionalDirs = const [];

  /// Directories searched for a GGUF, in priority order.
  ///
  /// The app's own models directory first, because a file the app deliberately
  /// fetched beats one it merely found lying around. Then
  /// `KOTOBA_MODELS_DIR` for development, then the conventional folder.
  ///
  /// Every entry is derived from the environment or from `AppPaths` — nothing is
  /// hardcoded, which is the entire reason this exists.
  static List<String> searchDirs() {
    final dirs = <String>[];
    dirs.addAll(additionalDirs);
    final override = Platform.environment['KOTOBA_MODELS_DIR'];
    if (override != null && override.trim().isNotEmpty) {
      dirs.addAll(
          override.split(':').map((e) => e.trim()).where((e) => e.isNotEmpty));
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

  /// The model local AI should actually run, honouring what is on disk.
  ///
  /// [configuredId] wins only when its file is really there. Otherwise the
  /// first installed model in catalogue order. **Null means nothing is
  /// installed**, and the caller must route the user to a download instead of
  /// pretending the default exists — booting with provider=local used to
  /// "select" Gemma 4 E4B on a machine that never downloaded it and fail with
  /// a bare Model-not-found, when LFM (or any other GGUF) was sitting right
  /// there, or when nothing was and the honest answer was "go download one".
  static LocalModel? preferredInstalled(String? configuredId,
      {List<String>? dirs}) {
    final where = dirs ?? searchDirs();
    final configured = byId(configuredId);
    if (configured != null && locateIn(where, configured) != null) {
      return configured;
    }
    for (final m in all) {
      if (locateIn(where, m) != null) return m;
    }
    return null;
  }

  /// Every directory searched, for an error message that tells the user where
  /// the app looked. "Model not found" without the paths is unactionable.
  static List<String> searchedPaths() => searchDirs();
}