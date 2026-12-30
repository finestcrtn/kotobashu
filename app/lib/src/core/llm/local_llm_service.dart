import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../brain/context_budget.dart';
import '../debug/debug_log.dart';

/// Finds the `llama-server` executable.
///
/// Like STT, the runtime needs a **native binary per platform and architecture**,
/// and like STT it used to be a `const` naming one machine's build tree. It is
/// not resolved here on purpose: the search order differs per platform (Windows
/// needs `llama-server.exe`, and the release layout nests by arch), and Phase 26d
/// will download it. This only removes the hardcoded absolute path so the guard
/// test passes and nothing can regress to it.
class LlamaRuntimeLocator {
  LlamaRuntimeLocator({this.runtimeRoot = '', this.devBinDir});

  /// `$AppPaths.modelsRoot/runtime`.
  ///
  /// **Mutable and set after construction, on purpose.** The data root is
  /// resolved asynchronously, so the app cannot build this locator in
  /// `initState` with the final value. Deferring the whole service to `_boot`
  /// was the first attempt and it threw `LateInitializationError` on
  /// `_localLlm.stop()` — a user can switch provider, or the widget can be
  /// disposed, before boot finishes. An empty string contributes one candidate
  /// that does not exist, which costs nothing; the adopted directories are
  /// searched either way.
  String runtimeRoot;

  /// A local build tree, supplied by the dev environment. Null in the app.
  final String? devBinDir;

  /// Conventional build directories, derived from `$HOME`.
  ///
  /// **This is what keeps the app working on a machine that built llama.cpp
  /// itself.** The first version searched only `runtimeRoot` plus an explicitly
  /// injected `devBinDir`, and the app injected neither — so replacing the
  /// hardcoded constant with a locator silently removed the *only* thing that
  /// found the engine. The result was "model failed to load" on the very machine
  /// that had a working Vulkan build, with nothing in the message pointing at
  /// the cause.
  ///
  /// Same rule the STT locator already follows: adopt what is already there,
  /// download only what is absent.
  static List<String> adoptedBinDirs() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return const [];
    return [
      p.join(home, '.local', 'share', 'kotoba-llama', 'llama.cpp', 'build',
          'bin'),
      p.join(home, 'llama.cpp', 'build', 'bin'),
    ];
  }

  /// Directories bundled with the app, relative to the executable.
  ///
  /// **This is how a shipped app finds its engine without a download.** The
  /// bundle carries `engines/llama-bin/` next to the executable, and this is
  /// the first place looked — bundled beats adopted, same rule as downloaded
  /// beats found. Per-platform builds ship only their own engines, so a macOS
  /// user never carries a Linux binary.
  static List<String> bundledBinDirs() {
    final override = Platform.environment['KOTOBA_LLAMA_BIN_DIR'];
    if (override != null && override.trim().isNotEmpty) {
      return override.split(':').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    // AppImage sets APPDIR to its mount point.
    final appDir = Platform.environment['APPDIR'];
    if (appDir != null && appDir.trim().isNotEmpty) {
      return [p.join(appDir.trim(), 'usr', 'bin', 'engines', 'llama-bin')];
    }
    try {
      final exe = File(Platform.resolvedExecutable);
      final dir = exe.parent.path;
       final dirs = <String>[p.join(dir, 'engines', 'llama-bin')];
       // Windows CMake (multi-config) places binaries under a Release/ subdir.
       if (Platform.isWindows) {
         dirs.add(p.join(dir, 'engines', 'llama-bin', 'Release'));
       }
       // macOS: .app bundle nests engines in Contents/MacOS/ or Contents/Resources/
       if (Platform.isMacOS) {
        dirs.add(p.join(dir, '..', 'Resources', 'engines', 'llama-bin'));
        dirs.add(p.join(dir, 'engines', 'llama-bin'));
      }
      return dirs;
    } catch (_) {
      return const [];
    }
  }

  String get _exeName =>
      Platform.isWindows ? 'llama-server.exe' : 'llama-server';

  /// Ordered candidates: the app's own runtime directory first, then a
  /// development build tree if one was supplied.
  List<String> candidates() => [
        // Bundled engine first — a binary the app ships beats one it merely
        // found lying around. Then the app's own runtime directory (downloads),
        // then a development build tree, then adopted (conventional) locations.
        for (final d in bundledBinDirs()) p.join(d, _exeName),
        p.join(runtimeRoot, _exeName),
        if (devBinDir != null) p.join(devBinDir!, _exeName),
        for (final d in adoptedBinDirs()) p.join(d, _exeName),
      ];

  String? resolve() {
    for (final c in candidates()) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }
}

/// Uses the official `llama-server` binary compiled with Vulkan as a local
/// microservice: spawn it as a background process and talk to its
/// OpenAI-compatible `http://127.0.0.1:<port>/v1` endpoint.
///
/// This intentionally bypasses a Dart FFI wrapper. The wrapper packages ship
/// CUDA-coupled prebuilts that can't drive an Intel-only iGPU; a natively
/// compiled `llama-server` (with `GGML_VULKAN=1`) offloads to Vulkan properly.
/// The wrapper's vendor has since deleted its repository, which is noted in
/// `PLAN.md` Phase 26 — there is currently no maintained alternative to
/// spawning the binary.
class LocalLlmService {
  LocalLlmService({LlamaRuntimeLocator? runtime}) : _runtime = runtime;

  /// Where to find `llama-server`. Injected by the app (from `AppPaths`) and by
  /// dev tooling; null falls back to the environment.
  final LlamaRuntimeLocator? _runtime;

  Process? _process;
  Process? _watcherProcess;
  String? _baseUrl;
  int? _gpuLayersUsed;

  /// The GGUF the currently running server was spawned with.
  ///
  /// Without this, `start` could not tell "already running, nothing to do" from
  /// "running the wrong model" and would return the existing URL for both. A
  /// model selected while the app is on local AI would then appear to work and
  /// change nothing, which is the worst possible outcome: the user selects a
  /// model, sees no error, and carries on talking to the old one.
  String? _modelPath;

  /// The GGUF currently loaded, or null when nothing is running.
  String? get runningModelPath => _modelPath;

  /// PID of the running server, or null. Test seam: a model switch has to be
  /// verified as a real process replacement, and "the URL changed" is not
  /// evidence — a relabelled process would also satisfy that.
  ///
  /// Deliberately not annotated `@visibleForTesting`: that annotation comes from
  /// `package:flutter/foundation.dart`, and importing it here would drag
  /// `dart:ui` into this file and break every pure-Dart tool that touches it
  /// (`dart run tool/…` cannot load `dart:ui`). The cost is that a lint cannot
  /// catch a production caller; the benefit is that `tool/local_model_check.dart`
  /// runs.
  int? get debugProcessPid => _process?.pid;

  /// True once [start] has succeeded.
  bool get isRunning => _process != null;

  /// The `llama-server` that would be used, or null.
  ///
  /// An explicit caller-supplied path wins, then the injected runtime
  /// directory, then `KOTOBA_LLAMA_SERVER`. The environment variable is last of
  /// the three on purpose: it is a development convenience, and it must not be
  /// able to redirect a shipped install away from the binary it downloaded.
  String? _resolveServerBinary() {
    final env = Platform.environment['KOTOBA_LLAMA_SERVER'];
    if (_runtime == null) {
      return (env != null && env.isNotEmpty) ? env : null;
    }
    return _runtime.resolve() ??
        ((env != null && env.isNotEmpty) ? env : null);
  }

  /// OpenAI-compatible base URL (`http://127.0.0.1:<port>/v1`) once running.
  String? get baseUrl => _baseUrl;

  /// The GPU layer count actually in use (99 = all on GPU, 0 = CPU fallback).
  int? get gpuLayersUsed => _gpuLayersUsed;

  /// Starts the server with the GGUF at [modelPath].
  ///
  /// Tries to offload [gpuLayers] to the GPU first; if the server fails to
  /// come up (e.g. Vulkan init fails), it falls back to CPU ([gpuLayers] 0).
  /// Returns the OpenAI-compatible base URL.
  Future<String> start({
    required String modelPath,
    int? gpuLayers,
    int? contextSize = kLocalContextTokens,
    int? threads,
    String? serverBinary,
  }) async {
    // Already serving THIS model: nothing to do. A different model means the
    // server has to be replaced, because a llama-server is bound to one GGUF
    // for its lifetime — there is no reload.
    if (_process != null) {
      if (_modelPath == modelPath) return _baseUrl!;
      DebugLog.log('LLM-ENGINE',
          'model change ${_modelPath ?? '-'} -> $modelPath, restarting');
      await _kill();
    }
    // Supported platforms: Linux, Windows, macOS. The subprocess logic is
    // identical; only the binary name and search paths differ (handled by
    // LlamaRuntimeLocator). Phase 26i covers packaging for each.
    if (!Platform.isLinux && !Platform.isWindows && !Platform.isMacOS) {
      throw UnsupportedError('LocalLlmService does not support this platform.');
    }

    final bin = serverBinary ?? _resolveServerBinary();
    if (bin == null || !File(bin).existsSync()) {
      final looked = _runtime?.candidates().join('\n  ') ??
          Platform.environment['KOTOBA_LLAMA_SERVER'] ??
          '(no runtime configured)';
      throw StateError(
        'llama-server was not found.\nLooked in:\n  $looked\n'
        'It is a native binary, one per platform; Phase 26d downloads it. '
        'In development, set KOTOBA_LLAMA_SERVER to a local build '
        '(cmake -B build -DGGML_VULKAN=1 && '
        'cmake --build build --config Release --target llama-server).',
      );
    }

    // On Intel Macs the Metal backend on a small discrete AMD GPU is much
    // slower than the AVX2 CPU path (benchmarked on 16 GB RAM / 4 GB VRAM:
    // 902-token prompt 117 s on Metal vs 9 s on CPU; Gemma 4 E2B full GPU
    // offload also crashed with GGML_ASSERT in ggml_metal_buffer_get_tensor).
    // Force CPU on Intel macOS so 2B/4B models stay fast and never exhaust
    // VRAM. Apple Silicon keeps Metal (unified memory is fast there).
    final macMetal = Platform.isMacOS ? await _useMacMetal() : true;
    final requested = (Platform.isMacOS && !macMetal) ? 0 : (gpuLayers ?? 99);
    final primary = requested == 0 ? 0 : requested;
    final candidates = <int>{primary, 0}.toList(); // GPU-first, CPU fallback

    // A crashed app or an aborted test can leave a llama-server running with
    // the model locked in RAM for good. Sweep them before booting a fresh one
    // so no leftover servers ever accumulate (Linux-only, best-effort).
    await _sweepOrphans(modelPath);

    Object? lastError;
    for (final ngl in candidates) {
      try {
        _baseUrl = await _spawn(
          bin,
          modelPath,
          gpuLayers: ngl,
          contextSize: contextSize,
          threads: threads,
        );
        _gpuLayersUsed = ngl;
        _modelPath = modelPath;
        return _baseUrl!;
      } catch (e) {
        lastError = e;
        await _kill();
      }
    }
    throw StateError('Failed to start llama-server: $lastError');
  }

  /// The shell watchdog that ties the server's lifetime to the app's.
  ///
  /// `exec` replaces the shell with the server, so the app's child process
  /// IS the server. The background loop watches the app's PID and sends
  /// SIGTERM to the server as soon as the app is gone — crash, force-quit or
  /// a normal exit. Its output is discarded so it never holds the app's
  /// stdout pipe open (which would keep `exitCode` pending forever).
  static const String _watchdogScript = r"""
( while kill -0 "$KOTOBA_APP_PID" 2>/dev/null; do sleep 1; done; kill -TERM "$$" 2>/dev/null ) >/dev/null 2>&1 &
exec "$@"
""";

  /// This process's own PID.
  ///
  /// Dart has no API for it, and the watchdog needs it. `sh -c 'echo $PPID'`
  /// reports the parent of that shell, which is us.
  static int? _appPidCache;
  static Future<int?> _appPid() async {
    if (_appPidCache != null) return _appPidCache;
    try {
      final res = await Process.run('/bin/sh', ['-c', r'echo $PPID']);
      _appPidCache = int.tryParse((res.stdout as String).trim());
    } catch (_) {
      _appPidCache = null;
    }
    return _appPidCache;
  }

  /// True on Apple Silicon (arm64) macOS, where Metal uses unified memory and
  /// is the fast path. False on Intel Macs, where the discrete GPU's Metal
  /// path is slower than CPU and exhausts small VRAM on 2B/4B models.
  static bool? _macMetalCache;
  static Future<bool> _useMacMetal() async {
    final cached = _macMetalCache;
    if (cached != null) return cached;
    var arm = false;
    try {
      final res = await Process.run('/usr/bin/uname', ['-m']);
      arm = (res.stdout as String).trim() == 'arm64';
    } catch (_) {}
    _macMetalCache = arm;
    DebugLog.log('LLM-ENGINE', 'macOS arch=${arm ? 'arm64' : 'x86_64'} metal=$arm');
    return arm;
  }

  /// Where the PID of the running `llama-server` is recorded.
  ///
  /// **The PID file is what makes orphan cleanup work inside the macOS
  /// sandbox.** The `pgrep`-based sweep below cannot see other processes from
  /// a sandboxed app, so a server left behind by a crashed or force-quit app
  /// survived — still holding the GGUF in RAM and the GPU — and the NEXT
  /// launch then failed to start its own server (it timed out waiting for the
  /// port). A PID file needs no process enumeration at all: the app knows
  /// exactly which PID it started.
  static String get _pidFile {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '';
    if (home.isEmpty) return p.join(Directory.systemTemp.path, 'kotoba-llama.pid');
    return p.join(home, '.local', 'share', 'kotoba-llama', 'llama-server.pid');
  }

  /// Kills a `llama-server` this app started earlier, recorded in the PID file.
  ///
  /// The file holds `pid|port`. The port is what makes the check precise:
  /// inside the macOS sandbox `ps` cannot see other processes, so the port is
  /// probed instead — if our server is still listening there, it is ours and
  /// the PID is safe to kill; if nothing answers, the orphan is already gone.
  /// Nothing is killed on a guess, because a recycled PID could belong to
  /// someone else's llama-server.
  Future<void> _killRecordedServer() async {
    try {
      final f = File(_pidFile);
      if (!f.existsSync()) return;
      final parts = f.readAsStringSync().trim().split('|');
      final pid = int.tryParse(parts.first);
      final port = parts.length > 1 ? int.tryParse(parts[1]) : null;
      if (pid == null || pid <= 0) {
        await f.delete();
        return;
      }
      var ours = false;
      // 1. The precise check, when `ps` is allowed to see other processes.
      if (!Platform.isWindows) {
        try {
          final res = await Process.run('ps', ['-p', '$pid', '-o', 'comm=']);
          final comm = (res.stdout as String).trim().toLowerCase();
          ours = comm.contains('llama-server');
        } catch (_) {
          ours = false;
        }
      } else {
        // Windows has no `ps`. Fall back to the image name via tasklist so a
        // recycled PID that now belongs to something else is not killed.
        try {
          final res = await Process.run('tasklist', ['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH']);
          final out = (res.stdout as String).toLowerCase();
          ours = out.contains('llama-server');
        } catch (_) {
          ours = false;
        }
      }
      // 2. The sandbox-safe check: our own server answers on its port.
      if (!ours && port != null && port > 0) {
        ours = await _isOurServerOnPort(port);
      }
      if (ours) {
        DebugLog.log('LLM-ENGINE',
            'killing recorded orphan llama-server pid=$pid port=$port');
        try {
          _killPid(pid);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          if (await _pidAlive(pid)) _killPid(pid, force: true);
        } catch (_) {}
      } else {
        DebugLog.log('LLM-ENGINE',
            'recorded server pid=$pid is not ours (nothing to clean)');
      }
      await f.delete();
    } catch (_) {
      // Best effort only.
    }
  }

  /// True when a llama-server answers on [port] with our model alias.
  Future<bool> _isOurServerOnPort(int port) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..idleTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/v1/models'));
      final res = await req.close().timeout(const Duration(seconds: 2));
      final body = await res.transform(utf8.decoder).join();
      await res.drain<void>();
      return res.statusCode == 200 && body.contains(_localAlias);
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// The alias the local server is started with; used to recognise our own
  /// server when the sandbox hides the process table.
  static const String _localAlias = 'local';

  /// Records the PID and port of the running server so a later launch can
  /// clean it up.
  void _recordServerPid(int pid, int port) {
    try {
      final f = File(_pidFile);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync('$pid|$port');
    } catch (_) {}
  }

  void _forgetServerPid() {
    try {
      final f = File(_pidFile);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Kills every `llama-server` process launched with [modelPath] (matching via
  /// its command line) that isn't ours — leftovers from crashes or tests. This
  /// guarantees the app never leaves orphan servers behind across restarts.
  Future<void> _sweepOrphans(String modelPath) async {
    // The PID file is the reliable path (see above); the pgrep sweep is a
    // best-effort extra that only works outside the sandbox.
    await _killRecordedServer();
    // Windows: no pgrep. Sweep by command line via WMI so a crashed/force-quit
    // app's leftover server (holding the GGUF and the GPU) is still removed,
    // keeping "only one llama-server ever" true on every platform.
    if (Platform.isWindows) {
      try {
        final needle = p.basename(modelPath);
        final ps = "Get-CimInstance Win32_Process | "
            "Where-Object { \$_.Name -eq 'llama-server.exe' -and "
            "\$_.CommandLine -like '*$needle*' } | "
            "ForEach-Object { \$_.ProcessId }";
        final res = await Process.run('powershell', ['-NoProfile', '-Command', ps]);
        final pids = (res.stdout as String)
            .split(RegExp(r'\\s+'))
            .map(int.tryParse)
            .where((p) => p != null && p > 0)
            .cast<int>()
            .toList();
        if (pids.isNotEmpty) {
          DebugLog.log('LLM-ENGINE',
              'windows orphan sweep: ${pids.length} found');
          for (final pid in pids) {
            try {
              _killPid(pid);
            } catch (_) {}
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
          for (final pid in pids) {
            try {
              if (await _pidAlive(pid)) _killPid(pid, force: true);
            } catch (_) {}
          }
        }
      } catch (_) {
        // best-effort
      }
      return;
    }
    if (!Platform.isLinux && !Platform.isMacOS) return;
    try {
      final res = await Process.run('pgrep', ['-f', modelPath]);
      if (res.exitCode != 0) return;
      final pids = (res.stdout as String)
          .split(RegExp(r'\s+'))
          .map(int.tryParse)
          .where((p) => p != null && p > 0)
          .cast<int>()
          .toList();
      if (pids.isEmpty) return;
      for (final pid in pids) {
        DebugLog.log('LLM-ENGINE', 'killing orphan llama-server pid=$pid');
        try {
          _killPid(pid);
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      for (final pid in pids) {
        try {
          if (await _pidAlive(pid)) _killPid(pid, force: true);
        } catch (_) {}
      }
      DebugLog.log('LLM-ENGINE', 'orphan sweep done (${pids.length} found)');
    } catch (_) {
      // pgrep unavailable? best-effort only.
    }
  }

  void _killPid(int pid, {bool force = false}) {
    if (Platform.isWindows) {
      try {
        Process.runSync('taskkill', ['/F', '/PID', '$pid']);
      } catch (_) {}
      try {
        Process.killPid(pid, ProcessSignal.sigkill);
      } catch (_) {}
      return;
    }
    Process.killPid(pid, force ? ProcessSignal.sigkill : ProcessSignal.sigterm);
  }

  Future<bool> _pidAlive(int pid) async {
    if (Platform.isWindows) {
      try {
        final r = await Process.run('tasklist', ['/FI', 'PID eq $pid', '/NH']);
        final out = (r.stdout as String);
        // tasklist prints "INFO: No tasks..." when nothing matches.
        return !out.contains('No tasks') && out.trim().isNotEmpty &&
            out.contains('$pid');
      } catch (_) {
        return true;
      }
    }
    try {
      final r = await Process.run('kill', ['-0', '$pid']);
      return r.exitCode == 0;
    } catch (_) {
      return true;
    }
  }

  Future<String> _spawn(
    String bin,
    String modelPath, {
    required int gpuLayers,
    int? contextSize,
    int? threads,
  }) async {
    final portSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = portSocket.port;
    await portSocket.close();
    final args = <String>[
      '-m', modelPath,
      '-ngl', '$gpuLayers',
      '--reasoning', 'off',
      '--alias', 'local',
      '--host', '127.0.0.1',
      '--port', '$port',
      '--jinja',
      '-ctk', 'q8_0',
      '-ctv', 'q8_0',
      '-b', '512',
      '-np', '1',
    ];
    if (contextSize != null) {
      args
        ..add('-c')
        ..add('$contextSize');
    }
    if (threads != null) {
      args
        ..add('-t')
        ..add('$threads');
    }
    // Intel Macs use CPU-only (see start()), where mmap is fast and no Metal
    // workaround is needed. Apple Silicon uses Metal with a resident model
    // (--load-mode none avoids slow mmap on unified memory) and concurrency
    // disabled only as a correctness guard for discrete AMD GPUs.
    final macMetal = Platform.isMacOS ? await _useMacMetal() : false;
    if (macMetal) {
      args
        ..add('--load-mode')
        ..add('none');
    }

    DebugLog.log(
      'LLM-ENGINE',
      'spawn llama-server gpuLayers=$gpuLayers args=${args.join(' ')}',
    );

    final env = Map<String, String>.from(Platform.environment);
    if (macMetal) {
      env['GGML_METAL_CONCURRENCY_DISABLE'] = '1';
    }

    // **The server must never outlive the app.** A `llama-server` that
    // survives the app keeps the GGUF in RAM and the GPU, and the next
    // launch then fails to start its own server (it times out waiting for the
    // port). `dispose()` kills the child, but a crash, a force-quit or a
    // SIGKILL never reaches it — and on macOS the app is sandboxed, so the
    // `pgrep` sweep cannot see leftovers from another process.
    //
    // So the server is started under a tiny watchdog that watches the app's
    // PID and terminates the server the moment the app is gone — however it
    // went. The watchdog `exec`s the server, so the app's child IS the
    // server: the PID the app knows, the PID the watchdog kills, and the PID
    // the PID file records are all the same one.
    var exec = bin;
    var execArgs = List<String>.from(args);
    if (!Platform.isWindows && File('/bin/sh').existsSync()) {
      final appPid = await _appPid();
      if (appPid != null) {
        env['KOTOBA_APP_PID'] = '$appPid';
        exec = '/bin/sh';
        // The wrapper `exec`s the server, so the binary must be the first
        // thing in "$@" — without it the shell tries to exec "-m".
        execArgs = <String>['-c', _watchdogScript, 'kotoba-llama-watchdog',
          bin, ...execArgs];
      }
    }

    final process = await Process.start(
      exec,
      execArgs,
      mode: ProcessStartMode.normal,
      environment: env,
    );
    _process = process;
    _recordServerPid(process.pid, port);

    // Windows has no /bin/sh watchdog. Spawn a hidden watcher that ties the
    // server's lifetime to the app's: when the app process is gone (normal
    // close, crash or force-quit), the watcher terminates the server. This is
    // what keeps "closing the app kills llama-server" true on Windows, where
    // the Unix exec-watchdog cannot run.
    if (Platform.isWindows) {
      try {
        final watcher = await Process.start(
          'powershell',
          <String>[
            '-NoProfile',
            '-WindowStyle',
            'Hidden',
            '-Command',
            '\$serverPid = ${process.pid}; '
                '\$parentPid = (Get-WmiObject Win32_Process '
                '-Filter "ProcessId=\$PID").ParentProcessId; '
                'if (-not \$parentPid) { exit }; '
                'while (Get-Process -Id \$parentPid -ErrorAction SilentlyContinue) '
                '{ Start-Sleep -Seconds 1 }; '
                'Stop-Process -Id \$serverPid -Force -ErrorAction SilentlyContinue',
          ],
          mode: ProcessStartMode.normal,
        );
        _watcherProcess = watcher;
      } catch (_) {
        // Best effort: PID-file sweep on next launch still cleans up.
      }
    }

    final baseUrlCompleter = Completer<String>();
    final listenRe = RegExp(r'listening on (http://\S+)');

    // The tail of the child's stderr, kept so a failure can say WHY instead of
    // just "exited (code N)".
    final stderrTail = <String>[];
    _pipeLines(process.stdout, (line) {
      final m = listenRe.firstMatch(line);
      if (m != null && !baseUrlCompleter.isCompleted) {
        baseUrlCompleter.complete('${m.group(1)}/v1');
      }
    });
    _pipeLines(process.stderr, (line) {
      final m = listenRe.firstMatch(line);
      if (m != null && !baseUrlCompleter.isCompleted) {
        baseUrlCompleter.complete('${m.group(1)}/v1');
      }
      stderrTail.add(line);
      if (stderrTail.length > 8) stderrTail.removeAt(0);
    });

    final healthClient = HttpClient();
    Future<void> pollHealth() async {
      // Cold Metal shader compilation on macOS can take well over 30s on
      // first launch from a fresh app bundle. Keep polling for the full
      // startup window (see _serverStartTimeout).
      for (var i = 0; i < 1800 && !baseUrlCompleter.isCompleted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (baseUrlCompleter.isCompleted) break;
        try {
          final req = await healthClient.getUrl(
              Uri.parse('http://127.0.0.1:$port/health'));
          final res = await req.close().timeout(const Duration(seconds: 1));
          await res.drain<void>();
          if (res.statusCode == 200 && !baseUrlCompleter.isCompleted) {
            baseUrlCompleter.complete('http://127.0.0.1:$port/v1');
          }
        } catch (_) {}
      }
      healthClient.close(force: true);
    }

    pollHealth();

    // Cold Metal shader compilation on a freshly installed macOS app can
    // take ~40s (the shader cache is keyed to the app bundle). A 30s timeout
    // killed the server mid-compile, so the cache never completed and every
    // launch failed. Give it a generous window; warm launches are ~1s.
    const serverStartTimeout = Duration(seconds: 180);
    final baseUrlOrExit = await Future.any<String>([
      baseUrlCompleter.future,
      process.exitCode.then((code) {
        final tail = stderrTail.isEmpty ? '' : '\n${stderrTail.join('\n')}';
        throw StateError(
          'llama-server exited (code $code) before listening '
          '(gpu-layers=$gpuLayers).$tail',
        );
      }),
    ]).timeout(serverStartTimeout, onTimeout: () {
      throw StateError('Timed out waiting for llama-server to listen '
          '(gpu-layers=$gpuLayers).');
    });

    DebugLog.log('LLM-ENGINE', 'listening $baseUrlOrExit gpuLayers=$gpuLayers');
    return baseUrlOrExit;
  }

  /// Forwarded log lines are just dropped (could be surfaced for debug).
  void _pipeLines(Stream<List<int>> stream, void Function(String) onLine) {
    var buffer = '';
    stream.listen((chunk) {
      buffer += utf8.decode(chunk, allowMalformed: true);
      while (true) {
        final i = buffer.indexOf('\n');
        if (i < 0) break;
        final line = buffer.substring(0, i);
        buffer = buffer.substring(i + 1);
        if (line.trim().isNotEmpty) onLine(line);
      }
    });
  }

  Future<bool> health() async {
    final proc = _process;
    if (proc == null) return false;
    try {
      // If the process has not terminated, exitCode future is pending; a quick
      // completion means it died. We just report alive unless killed/crashed.
      var alive = true;
      proc.exitCode.then((_) => alive = false);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return alive && _baseUrl != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() => _kill();

  Future<void> _kill() async {
    final proc = _process;
    final watcher = _watcherProcess;
    _process = null;
    _watcherProcess = null;
    _forgetServerPid();
    _baseUrl = null;
    _gpuLayersUsed = null;
    _modelPath = null;
    if (watcher != null) {
      try {
        watcher.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
    if (proc != null) {
      DebugLog.log('LLM-ENGINE', 'stopping llama-server…');
      // On Windows, SIGTERM is not supported — proc.kill(sigterm) silently
      // does nothing and the process lives on. Use SIGKILL (TerminateProcess
      // on Windows) directly. On Unix, try SIGTERM first for a graceful
      // shutdown, then SIGKILL as fallback.
      if (Platform.isWindows) {
        try {
          proc.kill(ProcessSignal.sigkill);
        } catch (_) {}
        return;
      }
      try {
        proc.kill(ProcessSignal.sigterm);
        await proc.exitCode.timeout(const Duration(seconds: 3));
      } catch (_) {
        try {
          proc.kill(ProcessSignal.sigkill);
        } catch (_) {}
      }
    }
  }
}
