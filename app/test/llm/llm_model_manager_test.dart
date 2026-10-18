import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:kotoba/src/core/llm/llm_model_manager.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('kotoba_llm_');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('downloads the model to the target path and renames atomically', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bytes = List<int>.generate(1024, (i) => i % 256);
    server.listen((req) async {
      req.response.statusCode = 200;
      req.response.headers.set('x-linked-size', bytes.length.toString());
      req.response.add(bytes);
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final manager = LlmModelManager(
      directory: root,
      baseUri: 'http://127.0.0.1:${server.port}/resolve/main/',
    );

    final progress = <double>[];
    final path = await manager.ensure(onProgress: progress.add);

    expect(path, manager.path);
    expect(File(path).existsSync(), isTrue);
    expect(File(path).lengthSync(), bytes.length);
    expect(File('$path.tmp').existsSync(), isFalse);
    expect(progress.any((p) => p > 0 && p <= 1), isTrue);
  });

  test('reuses an existing model without downloading', () async {
    final target = LlmModelManager(directory: root).path;
    final dir = Directory(p.dirname(target));
    await dir.create(recursive: true);
    await File(target).writeAsBytes(List.filled(100, 1));

    var downloaded = false;
    final manager = LlmModelManager(directory: root, baseUri: 'http://127.0.0.1:1/');
    final path = await manager.ensure(onProgress: (_) => downloaded = true);
    expect(path, target);
    expect(downloaded, isFalse);
  });

  test('throws and cleans the partial file on a failed download', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 200;
      req.response.add([1, 2, 3]);
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final manager = LlmModelManager(
      directory: root,
      baseUri: 'http://127.0.0.1:${server.port}/',
      expectedBytes: 9999,
    );

    await expectLater(manager.ensure(), throwsA(isA<StateError>()));
    expect(File(manager.path).existsSync(), isFalse);
    expect(File('${manager.path}.tmp').existsSync(), isFalse);
  });

  test('rejects a non-200 response with a clear error', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.statusCode = 404;
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));

    final manager = LlmModelManager(
      directory: root,
      baseUri: 'http://127.0.0.1:${server.port}/',
    );
    await expectLater(manager.ensure(), throwsA(isA<StateError>()));
  });
}
