// The compact dark-theme switch in the main settings menu must react on the
// same tap, without closing and reopening the popup menu.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kotoba_theme_switch_');
    AppThemeController.setFromConfig('light', 'indigo');
  });

  tearDown(() async {
    AppThemeController.setFromConfig('light', 'indigo');
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  testWidgets('dark theme switch toggles both ways while the menu is open', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatPage(
          storageRoot: temp.path,
          bootLlm: false,
          paths: AppPaths(
            dataRoot: temp.path,
            modelsRoot: '${temp.path}/models',
            cacheRoot: '${temp.path}/cache',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Dark theme'), findsOneWidget);
    expect(AppThemeController.isDark, isFalse);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(AppThemeController.isDark, isTrue);
    expect(
      tester.widget<Switch>(find.byType(Switch).first).value,
      isTrue,
      reason: 'the switch must flip in the open menu',
    );

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(AppThemeController.isDark, isFalse);
    expect(
      tester.widget<Switch>(find.byType(Switch).first).value,
      isFalse,
      reason: 'the second tap must flip back without reopening the menu',
    );
  });
}
