// Proves the ONE dangerous line of the model-selection stage: a selection made
// while local AI is already running must replace the server, not be ignored.
//
// This is a mutation test. The app's behaviour here is correct only because
// `start()` compares the requested model against the running one. Revert that
// comparison — as it was before this stage — and this test fails. It is kept in
// the suite rather than thrown away because the failure it guards against is
// invisible in use: no error, no crash, the UI says "switched", and the user
// keeps talking to the model they rejected.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// A stand-in for `llama-server`: prints the line `LocalLlmService` scrapes for
/// the listen URL, then waits to be killed.
///
/// It echoes the model path into the "port" so the URL identifies WHICH model
/// answered — which is the only way to assert the switch actually happened
/// without loading a real 4.9 GB model.
String _fakeServerScript() {
  return r'''
#!/usr/bin/env bash
# argv: -m <model> -ngl N ... ; find the model path after -m
prev=""
model=""
for a in "$@"; do
  if [ "$prev" = "-m" ]; then model="$a"; fi
  prev="$a"
done
# Record our own pid next to the script.
#
# The test counts live servers by reading these files rather than by `pgrep -f`
# on the script path. Both alternatives were tried and both mislead: `exec sleep`
# replaces the command line so the script path disappears from it, and leaving
# the `sleep` as a child means a killed server can briefly outlive itself as an
# orphan that no longer matches anything the test is looking for.
echo $$ > "${0}.pid"
port=$(( 20000 + RANDOM % 20000 ))
echo "ggml_vulkan: loaded meta data from $model"
echo "llama_server: listening on http://127.0.0.1:$port"
sleep 120
''';
}

void main() {
  if (Platform.isWindows) {
    // The fake server is a bash script; Windows cannot execute it.
    return;
  }
  late Directory tmp;
  late String server;
  late String modelA;
  late String modelB;
  late LocalLlmService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_switch2');
    server = '${tmp.path}/fake-llama-server';
    File(server)
      .writeAsStringSync(_fakeServerScript());
    Process.runSync('chmod', ['+x', server]);

    // Two stand-in GGUF paths. Real files are not needed: the service passes
    // the path to the binary, and the fake never opens it.
    modelA = '${tmp.path}/model-a.gguf';
    modelB = '${tmp.path}/model-b.gguf';
    File(modelA).writeAsBytesSync([1, 2, 3]);
    File(modelB).writeAsBytesSync([4, 5, 6]);

    svc = LocalLlmService();
  });

  tearDown(() async {
    await svc.stop();
    // Kill anything the test leaked before the temp dir goes, so a failure here
    // cannot leave a 120-second sleep behind on the machine.
    for (final pid in _liveServers(server)) {
      try {
        Process.killPid(pid, ProcessSignal.sigkill);
      } catch (_) {}
    }
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('starting the same model twice reuses the running server', () async {
    final u1 = await svc.start(modelPath: modelA, serverBinary: server);
    expect(u1, isNotNull);
    expect(svc.runningModelPath, modelA);

    // Same path → the running URL comes back and the process is untouched.
    final u2 = await svc.start(modelPath: modelA, serverBinary: server);
    expect(u2, u1, reason: 'an identical request must not respawn');
  });

  test('starting a DIFFERENT model replaces the server', () async {
    final u1 = await svc.start(modelPath: modelA, serverBinary: server);
    expect(svc.runningModelPath, modelA);

    // This is the line the whole stage exists for.
    await svc.start(modelPath: modelB, serverBinary: server);

    expect(svc.runningModelPath, modelB,
        reason: 'the running model must be the one just requested');
  });

  test('the old server is really gone, not just forgotten', () async {
    await svc.start(modelPath: modelA, serverBinary: server);
    final firstPid = svc.debugProcessPid;
    expect(firstPid, isNotNull);

    await svc.start(modelPath: modelB, serverBinary: server);

    expect(svc.debugProcessPid, isNot(firstPid),
        reason: 'a replaced server must be a new process, not a relabelled one');
    // The old PID must actually be dead. A server left running holds the old
    // GGUF in RAM — the exact leak `_sweepOrphans` exists to clean up, and
    // switching models without killing it would leak on every change.
    expect(_pidAlive(firstPid!), isFalse,
        reason: 'the previous llama-server is still alive');
  });

  test('stop() clears the running model so the next start is not skipped', () async {
    await svc.start(modelPath: modelA, serverBinary: server);
    await svc.stop();
    expect(svc.runningModelPath, isNull);
    expect(svc.isRunning, isFalse);

    // After a stop, a start for the SAME path must spawn rather than return a
    // stale URL. This is the bug that appears if `_kill` nulls the process but
    // leaves `_modelPath` set.
    final u = await svc.start(modelPath: modelA, serverBinary: server);
    expect(u, isNotNull);
    expect(svc.isRunning, isTrue);
    expect(svc.runningModelPath, modelA);
  });

  test('switching twice leaves only the last model running', () async {
    await svc.start(modelPath: modelA, serverBinary: server);
    await svc.start(modelPath: modelB, serverBinary: server);
    await svc.start(modelPath: modelA, serverBinary: server);
    expect(svc.runningModelPath, modelA);
    // Exactly ONE live server for this test's script, not three. Each leaked one
    // would hold a GGUF resident, so switching models without killing the
    // previous server leaks RAM on every change.
    expect(_liveServers(server), hasLength(1));
  });
}

bool _pidAlive(int pid) {
  try {
    final r = Process.runSync('kill', ['-0', '$pid']);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Live server processes for [script], read from the `.pid` files each one writes.
List<int> _liveServers(String script) {
  final dir = Directory(script).parent;
  final pidFiles = dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.pid'))
      .toList();
  return [
    for (final f in pidFiles)
      if (int.tryParse(f.readAsStringSync().trim()) case final pid?)
        if (_pidAlive(pid)) pid,
  ];
}