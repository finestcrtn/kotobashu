// Loads bundled premade CustomDrill resource sheets. Adding a new lesson is
// just dropping another JSON file into assets/custom_drill/premade/.
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import 'custom_drill_resource.dart';

const String kCustomDrillPremadePrefix = 'assets/custom_drill/premade/';

Future<List<DrillResource>> loadPremadeDrillResources({
  AssetBundle? bundle,
}) async {
  final assets = bundle ?? rootBundle;
  final names = <String>[];
  try {
    final manifest = await AssetManifest.loadFromAssetBundle(assets);
    names.addAll(
      manifest
          .listAssets()
          .where(
            (a) =>
                a.startsWith(kCustomDrillPremadePrefix) && a.endsWith('.json'),
          )
          .toList()
        ..sort(),
    );
  } catch (_) {
    names.add('${kCustomDrillPremadePrefix}daily_life.json');
  }
  final out = <DrillResource>[];
  for (final name in names) {
    try {
      final raw = await assets.loadString(name);
      final parsed = DrillResource.tryParse(jsonDecode(raw));
      if (parsed == null) continue;
      out.add(
        DrillResource(
          version: parsed.version,
          topic: parsed.topic,
          level: parsed.level,
          targetLang: parsed.targetLang,
          nativeLang: parsed.nativeLang,
          source: DrillResourceSource.premade,
          words: parsed.words,
          sentences: parsed.sentences,
        ),
      );
    } catch (_) {
      // One malformed premade file must not hide the other lessons.
    }
  }
  return out;
}
