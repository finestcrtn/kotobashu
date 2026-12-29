// Background isolate owning TinyAsrNative.
//
// All model loads, language identification and decoding happen here, so the UI
// isolate never blocks on native work. Commands are processed strictly in send
// order, which means a pair switch sent before a decode has always finished
// unloading/loading packs before that decode starts.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'tinyasr_native.dart';

class TinyAsrWorker {
  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _nextId = 0;
  bool _started = false;

  Future<void> start({
    required String libraryPath,
    required String modelsDir,
    required int threads,
    required String native,
    required String target,
  }) async {
    if (_started) return;
    final ready = Completer<SendPort>();
    final receive = ReceivePort();
    _receivePort = receive;
    receive.listen((msg) {
      if (msg is SendPort) {
        if (!ready.isCompleted) ready.complete(msg);
        return;
      }
      if (msg is Map) {
        final id = msg['id'];
        final c = id is int ? _pending.remove(id) : null;
        if (c != null && !c.isCompleted) {
          c.complete(Map<String, dynamic>.from(msg));
        }
      }
    });
    _isolate = await Isolate.spawn(_workerEntry, receive.sendPort);
    _sendPort = await ready.future;
    await _request({
      'cmd': 'init',
      'libraryPath': libraryPath,
      'modelsDir': modelsDir,
      'threads': threads,
      'native': native,
      'target': target,
    });
    _started = true;
  }

  Future<Map<String, dynamic>> _request(Map<String, dynamic> cmd) async {
    final port = _sendPort;
    if (port == null) throw StateError('TinyAsrWorker not started');
    final id = _nextId++;
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    port.send({...cmd, 'id': id});
    return c.future;
  }

  Future<void> load() async {
    await _request({'cmd': 'load'});
  }

  void updateLanguagePair({required String native, required String target}) {
    _sendPort?.send({
      'cmd': 'updatePair',
      'native': native,
      'target': target,
    });
  }

  Future<TinyAsrDecodeResult> decode(Float32List pcm16k, {String? language}) async {
    final res = await _request({
      'cmd': 'decode',
      'pcm': pcm16k,
      'language': language,
    });
    if (res['error'] != null) {
      throw StateError('TinyASR decode failed: ${res['error']}');
    }
    final rawScores = res['scores'];
    return TinyAsrDecodeResult(
      text: (res['text'] as String?) ?? '',
      lang: (res['lang'] as String?) ?? '',
      scores: rawScores is Map
          ? {
              for (final e in rawScores.entries)
                e.key.toString(): (e.value as num).toDouble(),
            }
          : const {},
      speechSec: ((res['speechSec'] as num?) ?? 0).toDouble(),
      margin: ((res['margin'] as num?) ?? 0).toDouble(),
      usedFallback: res['usedFallback'] == true,
      usedSessionRetry: res['usedSessionRetry'] == true,
      chunks: res['chunks'] is List
          ? [
              for (final c in res['chunks'] as List)
                if (c is Map)
                  TinyAsrChunkInfo.fromJson(Map<String, dynamic>.from(c)),
            ]
          : const [],
    );
  }

  Future<void> dispose() async {
    if (!_started) return;
    try {
      await _request({'cmd': 'dispose'});
    } catch (_) {}
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    _started = false;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('TinyAsrWorker disposed'));
      }
    }
    _pending.clear();
  }
}

Future<void> _workerEntry(SendPort main) async {
  final commands = ReceivePort();
  main.send(commands.sendPort);
  TinyAsrNative? native;
  await for (final msg in commands) {
    if (msg is! Map) continue;
    final cmd = msg['cmd'];
    final id = msg['id'];
    final reply = <String, dynamic>{'id': id};
    try {
      switch (cmd) {
        case 'init':
          native = TinyAsrNative(
            libraryPath: msg['libraryPath'] as String,
            modelsDir: msg['modelsDir'] as String,
            threads: (msg['threads'] as int?) ?? 2,
            native: (msg['native'] as String?) ?? 'en',
            target: (msg['target'] as String?) ?? 'ja',
          );
          reply['ok'] = true;
        case 'load':
          native!.load();
          reply['ok'] = true;
          reply['packs'] = native.loadedPacks;
        case 'updatePair':
          native!.updateLanguagePair(
            native: msg['native'] as String,
            target: msg['target'] as String,
          );
          reply['ok'] = true;
          reply['packs'] = native.loadedPacks;
        case 'decode':
          final sw = Stopwatch()..start();
          final r = native!.decode(
            msg['pcm'] as Float32List,
            language: msg['language'] as String?,
          );
          sw.stop();
          reply
            ..['text'] = r.text
            ..['lang'] = r.lang
            ..['scores'] = r.scores
            ..['speechSec'] = r.speechSec
            ..['margin'] = r.margin
            ..['usedFallback'] = r.usedFallback
            ..['usedSessionRetry'] = r.usedSessionRetry
            ..['chunks'] = [for (final c in r.chunks) c.toJson()]
            ..['elapsedMs'] = sw.elapsedMilliseconds;
        case 'dispose':
          native?.dispose();
          native = null;
          reply['ok'] = true;
        default:
          reply['error'] = 'unknown command: $cmd';
      }
    } catch (e) {
      reply['error'] = '$e';
    }
    main.send(reply);
    if (cmd == 'dispose') break;
  }
  commands.close();
}
