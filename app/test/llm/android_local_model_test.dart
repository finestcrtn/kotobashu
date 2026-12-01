import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Android local model catalogue', () {
    test('offers exactly one LiteRT-LM model', () {
      expect(LocalModelCatalog.androidAll, hasLength(1));
      final m = LocalModelCatalog.androidAll.single;
      expect(m.id, 'gemma-4-e2b-litertlm');
      expect(m.fileName, endsWith('.litertlm'));
      expect(m.sizeBytes, 2588147712);
      expect(m.artifact, isNotNull);
      expect(m.artifact!.repo, 'litert-community/gemma-4-E2B-it-litert-lm');
      expect(
        m.artifact!.commit,
        '2e12bfd869b2962984f97a1f2a26807316d534cc',
      );
      expect(m.artifact!.gated, isFalse);
      expect(
        m.artifact!.sha256,
        '181938105e0eefd105961417e8da75903eacda102c4fce9ce90f50b97139a63c',
      );
    });

    test('desktop catalogue does not contain the LiteRT-LM file', () {
      expect(
        LocalModelCatalog.all.map((m) => m.fileName),
        isNot(contains('gemma-4-E2B-it.litertlm')),
      );
      expect(
        LocalModelCatalog.modelsFor(android: true),
        same(LocalModelCatalog.androidAll),
      );
      expect(LocalModelCatalog.modelsFor(android: false), same(LocalModelCatalog.all));
    });

    test('a desktop model id resolves to the Android model', () {
      expect(
        LocalModelCatalog.resolveIdFor(
          LocalModelCatalog.gemmaE4B.id,
          android: true,
        ).id,
        LocalModelCatalog.gemma4Mobile.id,
      );
      expect(
        LocalModelCatalog.resolveIdFor(null, android: true).id,
        LocalModelCatalog.gemma4Mobile.id,
      );
      // Desktop behavior is unchanged.
      expect(
        LocalModelCatalog.resolveIdFor(null, android: false).id,
        LocalModelCatalog.fallback.id,
      );
    });

    test('only the platform catalogue is considered installed', () async {
      final dir = await Directory.systemTemp.createTemp('kotoba-llm-');
      addTearDown(() => dir.delete(recursive: true));

      // A GGUF from the desktop catalogue is not an Android model, even when
      // it is the file the user selected.
      final gguf = File(p.join(dir.path, LocalModelCatalog.gemmaE2B.fileName));
      await gguf.writeAsBytes([1, 2, 3]);
      expect(
        LocalModelCatalog.preferredInstalledFor(
          LocalModelCatalog.gemmaE2B.id,
          android: true,
          dirs: [dir.path],
        ),
        isNull,
      );

      final litert = File(
        p.join(dir.path, LocalModelCatalog.gemma4Mobile.fileName),
      );
      await litert.writeAsBytes([1, 2, 3]);
      expect(
        LocalModelCatalog.preferredInstalledFor(
          LocalModelCatalog.gemmaE2B.id,
          android: true,
          dirs: [dir.path],
        )?.id,
        LocalModelCatalog.gemma4Mobile.id,
      );
      expect(
        LocalModelCatalog.preferredInstalledFor(
          LocalModelCatalog.gemma4Mobile.id,
          android: true,
          dirs: [dir.path],
        )?.id,
        LocalModelCatalog.gemma4Mobile.id,
      );
    });
  });
}
