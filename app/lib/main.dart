import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'src/app_startup.dart';

void main() {
  runApp(const KotobaApp());
}

class KotobaApp extends StatelessWidget {
  const KotobaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF4F46E5),
      primary: const Color(0xFF4F46E5),
      onPrimary: Colors.white,
      secondary: const Color(0xFF10B981),
      tertiary: const Color(0xFFEF4444),
      surface: Colors.white,
      onSurface: const Color(0xFF2D3748),
      brightness: Brightness.light,
    );

    final baseText = GoogleFonts.interTextTheme();
    final text = baseText.copyWith(
      displaySmall: baseText.displaySmall?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.4,
      ),
      headlineSmall: baseText.headlineSmall?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        height: 1.5,
        color: const Color(0xFF2D3748),
      ),
      bodyLarge: baseText.bodyLarge?.copyWith(fontSize: 16, height: 1.5),
      bodyMedium: baseText.bodyMedium?.copyWith(fontSize: 16),
      bodySmall: baseText.bodySmall?.copyWith(
        fontSize: 14,
        color: const Color(0xFF718096),
      ),
    );

    return MaterialApp(
      title: 'Kotobashu',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFFF8F9FA),
        fontFamily: GoogleFonts.inter().fontFamily,
        textTheme: text,
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          titleTextStyle: text.headlineSmall,
          iconTheme: IconThemeData(color: scheme.onSurface),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          margin: EdgeInsets.zero,
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            backgroundColor: const Color(0xFFF3F4F6),
            foregroundColor: const Color(0xFF4F46E5),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.all(10),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF2D3748),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      // Not `ChatPage` directly any more: first launch has to pass through
      // onboarding, and the decision needs a resolved storage root before it can
      // be made. `Startup` owns that gate.
      home: const Startup(),
    );
  }
}