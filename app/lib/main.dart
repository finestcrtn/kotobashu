import 'package:flutter/material.dart';

import 'src/app_startup.dart';
import 'src/core/theme/app_theme.dart';

void main() {
  runApp(const KotobaApp());
}

class KotobaApp extends StatelessWidget {
  const KotobaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppThemeController.themeMode,
        AppThemeController.preset,
      ]),
      builder: (context, _) {
        final preset = AppThemeController.preset.value;
        final mode = AppThemeController.themeMode.value;
        return MaterialApp(
          title: 'Kotobashu',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.themeFor(preset, ThemeMode.light),
          darkTheme: AppTheme.themeFor(preset, ThemeMode.dark),
          themeMode: mode,
          themeAnimationDuration: AppMotion.transition,
          themeAnimationCurve: AppMotion.standardCurve,
          // Not `ChatPage` directly any more: first launch has to pass through
          // onboarding, and the decision needs a resolved storage root before it
          // can be made. `Startup` owns that gate.
          home: const Startup(),
        );
      },
    );
  }
}
