import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../lang/pair_config.dart';
import '../speech/edge_tts_client.dart';
import '../speech/voice_catalog.dart';

/// A complete color palette for one brightness of one theme preset.
///
/// Only base colors are stored here. Containers and "on container" colors are
/// derived at build time so a palette stays compact and every surface keeps
/// enough contrast with the active ink color.
@immutable
class AppPalette {
  const AppPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceSoft,
    required this.surfaceRaised,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.line,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.error,
    required this.hint,
    required this.translate,
    required this.suggest,
    required this.replay,
    required this.mistake,
    required this.fix,
    required this.onAccent,
    required this.shadow,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceSoft;
  final Color surfaceRaised;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color line;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color error;
  final Color hint;
  final Color translate;
  final Color suggest;
  final Color replay;
  final Color mistake;
  final Color fix;
  final Color onAccent;
  final Color shadow;
}

/// A user-selectable professional theme. Each preset ships a light and a dark
/// palette so switching brightness never falls back to a generic inversion.
@immutable
class ThemePreset {
  const ThemePreset({
    required this.id,
    required this.label,
    required this.description,
    required this.light,
    required this.dark,
  });

  final String id;
  final String label;
  final String description;
  final AppPalette light;
  final AppPalette dark;

  AppPalette paletteFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// Curated themes inspired by professional learning, wellness, and workspace
/// products. Hues are muted to reduce eye strain during long sessions.
/// Tool accents keep the same hue family across themes so a learner always
/// recognises hint / translate / suggest / replay by color.
final List<ThemePreset> kThemePresets = [
  // 1. Sage & Slate — calm default, muted green with slate neutrals.
  const ThemePreset(
    id: 'sage',
    label: 'Sage & Slate',
    description: 'Calm sage green on soft slate. Easy on the eyes for long study sessions.',
    light: AppPalette(
      canvas: Color(0xFFF4F7F4),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFEBF1EC),
      surfaceRaised: Color(0xFFDCE6DE),
      ink: Color(0xFF24312B),
      inkSecondary: Color(0xFF53635A),
      inkMuted: Color(0xFF5F6F65),
      line: Color(0xFFD7E1D9),
      primary: Color(0xFF3F6F5F),
      secondary: Color(0xFF8A6A3B),
      tertiary: Color(0xFFB25A4A),
      error: Color(0xFFB23B3B),
      hint: Color(0xFF9A6B1F),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFF2C4BC),
      fix: Color(0xFFC4E8D3),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF1E2B24),
    ),
    dark: AppPalette(
      canvas: Color(0xFF151C19),
      surface: Color(0xFF1E2723),
      surfaceSoft: Color(0xFF28332E),
      surfaceRaised: Color(0xFF34423B),
      ink: Color(0xFFE8F0EA),
      inkSecondary: Color(0xFFB8C8BD),
      inkMuted: Color(0xFFA5B7AA),
      line: Color(0xFF36463D),
      primary: Color(0xFF8FC2AC),
      secondary: Color(0xFFD9B884),
      tertiary: Color(0xFFE79A86),
      error: Color(0xFFF08D86),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFE8A79B),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF14231D),
      shadow: Color(0xFF000000),
    ),
  ),

  // 2. Indigo Ink — softened indigo, no neon blue.
  const ThemePreset(
    id: 'indigo',
    label: 'Indigo Ink',
    description: 'Deep indigo with cool greys. Focused and professional without the glare.',
    light: AppPalette(
      canvas: Color(0xFFF5F5FA),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFECECF5),
      surfaceRaised: Color(0xFFDEDEF0),
      ink: Color(0xFF26283A),
      inkSecondary: Color(0xFF585B72),
      inkMuted: Color(0xFF64677E),
      line: Color(0xFFDADAF0),
      primary: Color(0xFF4A4E9E),
      secondary: Color(0xFF7A5B8C),
      tertiary: Color(0xFFB85B6A),
      error: Color(0xFFB33A4A),
      hint: Color(0xFF9A6B1F),
      translate: Color(0xFF5E5AA6),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFF0C0C6),
      fix: Color(0xFFCDE8D8),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF1C1E2C),
    ),
    dark: AppPalette(
      canvas: Color(0xFF171822),
      surface: Color(0xFF202132),
      surfaceSoft: Color(0xFF2A2C42),
      surfaceRaised: Color(0xFF363954),
      ink: Color(0xFFECECF8),
      inkSecondary: Color(0xFFBABBD2),
      inkMuted: Color(0xFFA7A9C2),
      line: Color(0xFF373A55),
      primary: Color(0xFFA6A8EA),
      secondary: Color(0xFFC9A6DC),
      tertiary: Color(0xFFE79AA6),
      error: Color(0xFFF08E97),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFAAA6F0),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFEAA7B0),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF1A1A34),
      shadow: Color(0xFF000000),
    ),
  ),

  // 3. Clay & Cream — warm editorial.
  const ThemePreset(
    id: 'clay',
    label: 'Clay & Cream',
    description: 'Warm terracotta and cream. A soft, coworking-space feel.',
    light: AppPalette(
      canvas: Color(0xFFFAF7F3),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFF2EAE2),
      surfaceRaised: Color(0xFFE7DCD2),
      ink: Color(0xFF342C25),
      inkSecondary: Color(0xFF655A50),
      inkMuted: Color(0xFF70655A),
      line: Color(0xFFE5DBD0),
      primary: Color(0xFF9A5A3C),
      secondary: Color(0xFF6B7A52),
      tertiary: Color(0xFFB8543A),
      error: Color(0xFFB03C36),
      hint: Color(0xFF8F6A1C),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF3B7A63),
      replay: Color(0xFF4E6E86),
      mistake: Color(0xFFF0C3B6),
      fix: Color(0xFFC9E4CB),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF2A211B),
    ),
    dark: AppPalette(
      canvas: Color(0xFF1C1917),
      surface: Color(0xFF26211E),
      surfaceSoft: Color(0xFF322B27),
      surfaceRaised: Color(0xFF403731),
      ink: Color(0xFFF2E9DE),
      inkSecondary: Color(0xFFC8B8A8),
      inkMuted: Color(0xFFB7A695),
      line: Color(0xFF443A33),
      primary: Color(0xFFDCA184),
      secondary: Color(0xFFAFC49A),
      tertiary: Color(0xFFE79A86),
      error: Color(0xFFF08D86),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFE8A79B),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF2E1A12),
      shadow: Color(0xFF000000),
    ),
  ),

  // 4. Ocean Mist — deep teal, restrained.
  const ThemePreset(
    id: 'ocean',
    label: 'Ocean Mist',
    description: 'Deep teal with slate neutrals. Clear, modern, and low-glare.',
    light: AppPalette(
      canvas: Color(0xFFF3F8F8),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFE8F1F1),
      surfaceRaised: Color(0xFFD8E7E7),
      ink: Color(0xFF22343A),
      inkSecondary: Color(0xFF526A70),
      inkMuted: Color(0xFF5E767C),
      line: Color(0xFFD3E3E3),
      primary: Color(0xFF2F6B78),
      secondary: Color(0xFF8A6A3B),
      tertiary: Color(0xFFB05A4F),
      error: Color(0xFFB23B3B),
      hint: Color(0xFF9A6B1F),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF3F6C93),
      mistake: Color(0xFFF2C4BC),
      fix: Color(0xFFC4E8D3),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF1B2B30),
    ),
    dark: AppPalette(
      canvas: Color(0xFF141C1F),
      surface: Color(0xFF1D282C),
      surfaceSoft: Color(0xFF27353A),
      surfaceRaised: Color(0xFF33454B),
      ink: Color(0xFFE6F0F1),
      inkSecondary: Color(0xFFB4C8CA),
      inkMuted: Color(0xFFA1B7BA),
      line: Color(0xFF35484D),
      primary: Color(0xFF8FC8D0),
      secondary: Color(0xFFD9B884),
      tertiary: Color(0xFFE79A86),
      error: Color(0xFFF08D86),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFE8A79B),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF12272C),
      shadow: Color(0xFF000000),
    ),
  ),

  // 5. Plum Dusk — muted plum.
  const ThemePreset(
    id: 'plum',
    label: 'Plum Dusk',
    description: 'Muted plum with warm greys. Calm and a little distinctive.',
    light: AppPalette(
      canvas: Color(0xFFF9F5F8),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFF1E9EF),
      surfaceRaised: Color(0xFFE5D8E2),
      ink: Color(0xFF332B32),
      inkSecondary: Color(0xFF635A62),
      inkMuted: Color(0xFF6E656D),
      line: Color(0xFFE3D8E1),
      primary: Color(0xFF7A4E6B),
      secondary: Color(0xFF5C7A6B),
      tertiary: Color(0xFFB8614A),
      error: Color(0xFFB03C50),
      hint: Color(0xFF9A6B1F),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFF0C0C6),
      fix: Color(0xFFC9E4D5),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF2A2028),
    ),
    dark: AppPalette(
      canvas: Color(0xFF1B171C),
      surface: Color(0xFF26212A),
      surfaceSoft: Color(0xFF322B37),
      surfaceRaised: Color(0xFF403746),
      ink: Color(0xFFF2E8F0),
      inkSecondary: Color(0xFFC8B8C6),
      inkMuted: Color(0xFFB7A6B5),
      line: Color(0xFF453A47),
      primary: Color(0xFFD6A8C6),
      secondary: Color(0xFFA8D0BE),
      tertiary: Color(0xFFE79AA6),
      error: Color(0xFFF08D97),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFEAA7B0),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF2C1826),
      shadow: Color(0xFF000000),
    ),
  ),

  // 6. Forest — deep green, warm paper.
  const ThemePreset(
    id: 'forest',
    label: 'Forest',
    description: 'Deep forest green with warm paper. Grounded and natural.',
    light: AppPalette(
      canvas: Color(0xFFF5F7F1),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFEDF1E7),
      surfaceRaised: Color(0xFFDDE6D6),
      ink: Color(0xFF263226),
      inkSecondary: Color(0xFF566456),
      inkMuted: Color(0xFF627062),
      line: Color(0xFFD8E1D3),
      primary: Color(0xFF3E6B45),
      secondary: Color(0xFF9A6B35),
      tertiary: Color(0xFFB0553E),
      error: Color(0xFFB03C36),
      hint: Color(0xFF8F6A1C),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFF0C3B6),
      fix: Color(0xFFC9E4CB),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF1E2A1E),
    ),
    dark: AppPalette(
      canvas: Color(0xFF161C16),
      surface: Color(0xFF1F2720),
      surfaceSoft: Color(0xFF29342B),
      surfaceRaised: Color(0xFF354338),
      ink: Color(0xFFEAF0E6),
      inkSecondary: Color(0xFFBCC9B8),
      inkMuted: Color(0xFFAAB9A5),
      line: Color(0xFF364638),
      primary: Color(0xFF93C69B),
      secondary: Color(0xFFD9B884),
      tertiary: Color(0xFFE79A86),
      error: Color(0xFFF08D86),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFE8A79B),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF152418),
      shadow: Color(0xFF000000),
    ),
  ),

  // 7. Graphite — neutral enterprise with amber accent.
  const ThemePreset(
    id: 'graphite',
    label: 'Graphite',
    description:
        'Neutral charcoal with a warm amber accent. Minimal and focused.',
    light: AppPalette(
      canvas: Color(0xFFF6F6F5),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFEDEDEB),
      surfaceRaised: Color(0xFFDFDFDC),
      ink: Color(0xFF24272B),
      inkSecondary: Color(0xFF565C63),
      inkMuted: Color(0xFF626870),
      line: Color(0xFFDCDCD9),
      primary: Color(0xFF4A4F57),
      secondary: Color(0xFF8A6A2F),
      tertiary: Color(0xFFA95243),
      error: Color(0xFFAE3834),
      hint: Color(0xFF8F6A1C),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFEFC2BA),
      fix: Color(0xFFC7E3D1),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF1B1E21),
    ),
    dark: AppPalette(
      canvas: Color(0xFF15181B),
      surface: Color(0xFF1F2428),
      surfaceSoft: Color(0xFF2A3035),
      surfaceRaised: Color(0xFF363E45),
      ink: Color(0xFFEDF0F2),
      inkSecondary: Color(0xFFBDC6CC),
      inkMuted: Color(0xFFAAB5BC),
      line: Color(0xFF38414A),
      primary: Color(0xFFC7CBD1),
      secondary: Color(0xFFD9B884),
      tertiary: Color(0xFFE79A86),
      error: Color(0xFFF08D86),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFE8A79B),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF1E2226),
      shadow: Color(0xFF000000),
    ),
  ),

  // 8. Lavender Fog — soft wellness violet.
  const ThemePreset(
    id: 'lavender',
    label: 'Lavender Fog',
    description:
        'Soft lavender with cool neutrals. Light, clean, and welcoming.',
    light: AppPalette(
      canvas: Color(0xFFF8F6FA),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFF0ECF5),
      surfaceRaised: Color(0xFFE2DBEC),
      ink: Color(0xFF2D2836),
      inkSecondary: Color(0xFF605A6B),
      inkMuted: Color(0xFF6B6576),
      line: Color(0xFFE0D9E8),
      primary: Color(0xFF6F6397),
      secondary: Color(0xFF5C8578),
      tertiary: Color(0xFFB96A5A),
      error: Color(0xFFB03C4C),
      hint: Color(0xFF9A6B1F),
      translate: Color(0xFF6D5AA0),
      suggest: Color(0xFF2E7D6B),
      replay: Color(0xFF4A6E8A),
      mistake: Color(0xFFF0C0C6),
      fix: Color(0xFFCDE8D8),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF231F2C),
    ),
    dark: AppPalette(
      canvas: Color(0xFF191721),
      surface: Color(0xFF23202D),
      surfaceSoft: Color(0xFF2E2A3B),
      surfaceRaised: Color(0xFF3A3549),
      ink: Color(0xFFF0EBF7),
      inkSecondary: Color(0xFFC4BCD2),
      inkMuted: Color(0xFFB3AAC2),
      line: Color(0xFF40394D),
      primary: Color(0xFFBCB0E0),
      secondary: Color(0xFFA8D0BE),
      tertiary: Color(0xFFE79AA6),
      error: Color(0xFFF08D97),
      hint: Color(0xFFE7C274),
      translate: Color(0xFFB6A6E8),
      suggest: Color(0xFF8FD3BC),
      replay: Color(0xFF9CC4E0),
      mistake: Color(0xFFEAA7B0),
      fix: Color(0xFFA8DCBE),
      onAccent: Color(0xFF241C36),
      shadow: Color(0xFF000000),
    ),
  ),

  // 9. Mono — black, white and grey only. The near-black / near-white ink and
  // canvas keep text crisp; the four tool accents are four distinct greys, and
  // surfaces step through soft greys so cards still separate from the canvas.
  // Error keeps a desaturated red because a grey error is easy to miss.
  const ThemePreset(
    id: 'mono',
    label: 'Mono',
    description:
        'Black, white and shades of grey. Quiet and code-editor clean.',
    light: AppPalette(
      canvas: Color(0xFFFAFAFA),
      surface: Color(0xFFFFFFFF),
      surfaceSoft: Color(0xFFF1F1F1),
      surfaceRaised: Color(0xFFE3E3E3),
      ink: Color(0xFF121212),
      inkSecondary: Color(0xFF4C4C4C),
      inkMuted: Color(0xFF666666),
      line: Color(0xFFD9D9D9),
      primary: Color(0xFF1C1C1C),
      secondary: Color(0xFF575757),
      tertiary: Color(0xFF787878),
      error: Color(0xFF8A2424),
      hint: Color(0xFF333333),
      translate: Color(0xFF5C5C5C),
      suggest: Color(0xFF808080),
      replay: Color(0xFFA0A0A0),
      mistake: Color(0xFFE8DBD9),
      fix: Color(0xFFD9E6DD),
      onAccent: Color(0xFFFFFFFF),
      shadow: Color(0xFF111111),
    ),
    dark: AppPalette(
      canvas: Color(0xFF0B0B0B),
      surface: Color(0xFF151515),
      surfaceSoft: Color(0xFF1E1E1E),
      surfaceRaised: Color(0xFF2A2A2A),
      ink: Color(0xFFF4F4F4),
      inkSecondary: Color(0xFFC4C4C4),
      inkMuted: Color(0xFFA6A6A6),
      line: Color(0xFF343434),
      primary: Color(0xFFE6E6E6),
      secondary: Color(0xFFB4B4B4),
      tertiary: Color(0xFF8C8C8C),
      error: Color(0xFFE8908A),
      hint: Color(0xFFDCDCDC),
      translate: Color(0xFFB8B8B8),
      suggest: Color(0xFF929292),
      replay: Color(0xFF707070),
      mistake: Color(0xFF4A3A38),
      fix: Color(0xFF35453C),
      onAccent: Color(0xFF141414),
      shadow: Color(0xFF000000),
    ),
  ),
];

/// The preset used on a fresh install and whenever config has no valid value.
const String kDefaultThemePresetId = 'indigo';

ThemePreset _preset(String id) =>
    kThemePresets.firstWhere((preset) => preset.id == id);

/// Legacy primitive accessors kept for tests and callers that reference the
/// default palette directly. New code should read from the active ColorScheme
/// or [AppSemanticColors] extension instead.
abstract final class AppColors {
  static const canvas = Color(0xFFF5F5FA);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceSoft = Color(0xFFECECF5);
  static const surfaceRaised = Color(0xFFDEDEF0);
  static const ink = Color(0xFF26283A);
  static const inkSecondary = Color(0xFF585B72);
  static const inkMuted = Color(0xFF64677E);
  static const line = Color(0xFFDADAF0);
  static const primary = Color(0xFF4A4E9E);
  static const onPrimary = Color(0xFFFFFFFF);
  static const primaryContainer = Color(0xFFE6E6F1);
  static const onPrimaryContainer = Color(0xFF26283A);
  static const secondary = Color(0xFF7A5B8C);
  static const onSecondary = Color(0xFFFFFFFF);
  static const secondaryContainer = Color(0xFFECE8EF);
  static const onSecondaryContainer = Color(0xFF26283A);
  static const tertiary = Color(0xFFB85B6A);
  static const onTertiary = Color(0xFFFFFFFF);
  static const tertiaryContainer = Color(0xFFF5E8EA);
  static const onTertiaryContainer = Color(0xFF26283A);
  static const error = Color(0xFFB33A4A);
  static const onError = Color(0xFFFFFFFF);
  static const errorContainer = Color(0xFFF4E3E6);
  static const onErrorContainer = Color(0xFF26283A);
  static const warning = Color(0xFF9A6B1F);
  static const warningContainer = Color(0xFFF1EAE0);
  static const mistakeHighlight = Color(0xFFF0C0C6);
  static const fixHighlight = Color(0xFFCDE8D8);
  static const shadow = Color(0xFF1C1E2C);
}

abstract final class AppDarkColors {
  static const canvas = Color(0xFF171822);
  static const surface = Color(0xFF202132);
  static const surfaceSoft = Color(0xFF2A2C42);
  static const surfaceRaised = Color(0xFF363954);
  static const ink = Color(0xFFECECF8);
  static const inkSecondary = Color(0xFFBABBD2);
  static const inkMuted = Color(0xFFA7A9C2);
  static const line = Color(0xFF373A55);
  static const primary = Color(0xFFA6A8EA);
  static const onPrimary = Color(0xFF1A1A34);
  static const primaryContainer = Color(0xFF383965);
  static const onPrimaryContainer = Color(0xFFECECF8);
  static const secondary = Color(0xFFC9A6DC);
  static const onSecondary = Color(0xFF1A1A34);
  static const secondaryContainer = Color(0xFF433552);
  static const tertiary = Color(0xFFE79AA6);
  static const error = Color(0xFFF08E97);
  static const warning = Color(0xFFE7C274);
  static const warningContainer = Color(0xFF403318);
  static const mistakeHighlight = Color(0xFFEAA7B0);
  static const fixHighlight = Color(0xFFA8DCBE);
  static const shadow = Color(0xFF000000);
}

/// Build an opaque tinted surface from an accent color. Keeping containers
/// derived (instead of hand-picked) means every theme stays internally
/// consistent and the "on" color is always the palette ink.
Color _container(Color accent, Color surface, Brightness brightness) =>
    Color.alphaBlend(
      accent.withValues(alpha: brightness == Brightness.dark ? 0.18 : 0.14),
      surface,
    );

/// Tool-specific accents that do not have a Material ColorScheme role.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.hint,
    required this.hintContainer,
    required this.translate,
    required this.translateContainer,
    required this.suggest,
    required this.suggestContainer,
    required this.replay,
    required this.replayContainer,
    required this.mistakeHighlight,
    required this.fixHighlight,
  });

  final Color warning;
  final Color warningContainer;
  final Color onWarningContainer;
  final Color hint;
  final Color hintContainer;
  final Color translate;
  final Color translateContainer;
  final Color suggest;
  final Color suggestContainer;
  final Color replay;
  final Color replayContainer;
  final Color mistakeHighlight;
  final Color fixHighlight;

  factory AppSemanticColors.fromPalette(
    AppPalette palette,
    Brightness brightness,
  ) {
    return AppSemanticColors(
      warning: palette.hint,
      warningContainer: _container(palette.hint, palette.surface, brightness),
      onWarningContainer: palette.ink,
      hint: palette.hint,
      hintContainer: _container(palette.hint, palette.surface, brightness),
      translate: palette.translate,
      translateContainer: _container(
        palette.translate,
        palette.surface,
        brightness,
      ),
      suggest: palette.suggest,
      suggestContainer: _container(
        palette.suggest,
        palette.surface,
        brightness,
      ),
      replay: palette.replay,
      replayContainer: _container(palette.replay, palette.surface, brightness),
      mistakeHighlight: palette.mistake,
      fixHighlight: palette.fix,
    );
  }

  static final AppSemanticColors light = AppSemanticColors.fromPalette(
    _preset(kDefaultThemePresetId).light,
    Brightness.light,
  );

  static final AppSemanticColors dark = AppSemanticColors.fromPalette(
    _preset(kDefaultThemePresetId).dark,
    Brightness.dark,
  );

  @override
  AppSemanticColors copyWith({
    Color? warning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? hint,
    Color? hintContainer,
    Color? translate,
    Color? translateContainer,
    Color? suggest,
    Color? suggestContainer,
    Color? replay,
    Color? replayContainer,
    Color? mistakeHighlight,
    Color? fixHighlight,
  }) {
    return AppSemanticColors(
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      hint: hint ?? this.hint,
      hintContainer: hintContainer ?? this.hintContainer,
      translate: translate ?? this.translate,
      translateContainer: translateContainer ?? this.translateContainer,
      suggest: suggest ?? this.suggest,
      suggestContainer: suggestContainer ?? this.suggestContainer,
      replay: replay ?? this.replay,
      replayContainer: replayContainer ?? this.replayContainer,
      mistakeHighlight: mistakeHighlight ?? this.mistakeHighlight,
      fixHighlight: fixHighlight ?? this.fixHighlight,
    );
  }

  @override
  AppSemanticColors lerp(covariant AppSemanticColors? other, double t) {
    if (other == null) return this;
    return AppSemanticColors(
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      onWarningContainer: Color.lerp(
        onWarningContainer,
        other.onWarningContainer,
        t,
      )!,
      hint: Color.lerp(hint, other.hint, t)!,
      hintContainer: Color.lerp(hintContainer, other.hintContainer, t)!,
      translate: Color.lerp(translate, other.translate, t)!,
      translateContainer: Color.lerp(
        translateContainer,
        other.translateContainer,
        t,
      )!,
      suggest: Color.lerp(suggest, other.suggest, t)!,
      suggestContainer: Color.lerp(
        suggestContainer,
        other.suggestContainer,
        t,
      )!,
      replay: Color.lerp(replay, other.replay, t)!,
      replayContainer: Color.lerp(replayContainer, other.replayContainer, t)!,
      mistakeHighlight: Color.lerp(
        mistakeHighlight,
        other.mistakeHighlight,
        t,
      )!,
      fixHighlight: Color.lerp(fixHighlight, other.fixHighlight, t)!,
    );
  }
}

abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Widest a normal action button may get. Buttons in stretched columns would
/// otherwise span the entire window, which reads as a banner, not a control.
/// Short buttons keep their natural size — this is a ceiling, not a fixed size.
const double kButtonMaxWidth = 360;

abstract final class AppRadii {
  static const double compact = 10;
  static const double control = 14;
  static const double card = 18;
  static const double feature = 22;
  static const double pill = 999;
}

abstract final class AppMotion {
  static const Duration tap = Duration(milliseconds: 100);
  static const Duration quick = Duration(milliseconds: 160);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration transition = Duration(milliseconds: 300);
  static const Duration listStagger = Duration(milliseconds: 40);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve standardCurve = Curves.easeInOutCubic;

  static Duration durationFor(BuildContext context, Duration duration) =>
      MediaQuery.of(context).disableAnimations ? Duration.zero : duration;
}

/// App-wide persisted appearance selection.
abstract final class AppThemeController {
  static final ValueNotifier<ThemeMode> themeMode = ValueNotifier(
    ThemeMode.light,
  );

  static final ValueNotifier<ThemePreset> preset = ValueNotifier(
    _preset(kDefaultThemePresetId),
  );

  static bool get isDark => themeMode.value == ThemeMode.dark;

  static ThemeMode fromConfig(Object? value) =>
      value == 'dark' ? ThemeMode.dark : ThemeMode.light;

  static ThemePreset presetFromConfig(Object? value) {
    if (value is String) {
      for (final candidate in kThemePresets) {
        if (candidate.id == value) return candidate;
      }
    }
    return _preset(kDefaultThemePresetId);
  }

  static void setFromConfig(Object? mode, [Object? presetValue]) {
    themeMode.value = fromConfig(mode);
    preset.value = presetFromConfig(presetValue);
  }
}

/// App-wide persisted "use the online provider for the Translate button".
///
/// A static notifier, exactly like [AppThemeController.themeMode]: the switch
/// lives inside a popup-menu route that the page cannot rebuild, so it listens
/// to this notifier directly and flips instantly in place.
abstract final class OnlineTranslationsController {
  // Off by default: local/older hardware keeps the original LLM tool until the
  // user opts into the faster online path.
  static final ValueNotifier<bool> enabled = ValueNotifier(false);

  static void setFromConfig(Object? value) =>
      enabled.value = value is bool ? value : false;
}

/// App-wide choice of tap-to-translate backend for API-backed pairs.
///
/// The same static-notifier pattern as [OnlineTranslationsController]: the
/// choice is displayed in the settings hub and in the open popup menu, neither
/// of which the chat page can rebuild, so both listen to this notifier.
abstract final class WordLookupSourceController {
  static final ValueNotifier<String> source = ValueNotifier(
    kWordLookupSourceGoogle,
  );

  static void setFromConfig(Object? value) =>
      source.value = wordLookupSourceFromConfig(value);
}

/// App-wide choice of TTS provider. Same static-notifier pattern as
/// [OnlineTranslationsController]: the switch lives in the settings popup and
/// flips there without the page rebuilding.
abstract final class OnlineTtsController {
  // Off by default, like every other online feature. A missing key must leave
  // an existing install offline and using its downloaded voice model.
  static final ValueNotifier<bool> enabled = ValueNotifier(false);

  static void setFromConfig(Object? value) =>
      enabled.value = value is bool ? value : false;
}

/// The single Edge persona used for every language. Static notifier because
/// the TTS settings page is pushed as a route and the settings hub cannot
/// rebuild it; both listen to this instead of holding their own copy.
abstract final class OnlineTtsVoiceController {
  static final ValueNotifier<String> persona = ValueNotifier(kEdgePersona);

  static void setFromConfig(Object? value) =>
      persona.value = edgePersonaFromConfig(value);
}

/// Speaking rate for the online provider, independent of the local model's
/// speed. Uses the same 0.5–1.0 range so the sliders feel identical.
abstract final class OnlineTtsSpeedController {
  static final ValueNotifier<double> speed = ValueNotifier(kDefaultSpeechSpeed);

  static void setFromConfig(Object? value) => speed.value = value is num
      ? clampSpeechSpeed(value.toDouble())
      : kDefaultSpeechSpeed;
}

/// Whether the hidden grammar proofreader runs after every reply.
///
/// Same static-notifier pattern as the other settings toggles: the switch
/// lives in the open settings popup, which ChatPage cannot rebuild, so both
/// the switch and the page listen to this notifier. Off by default: a missing
/// key leaves an existing install with the manual button instead of an extra
/// LLM call on every turn.
abstract final class AutoGrammarCheckController {
  static final ValueNotifier<bool> enabled = ValueNotifier(false);

  static void setFromConfig(Object? value) =>
      enabled.value = value is bool ? value : false;
}

/// Whether the "How to say that" tool explains its translation immediately.
///
/// Same static-notifier pattern as [AutoGrammarCheckController]: the switch
/// lives in the open settings popup, which ChatPage cannot rebuild. On by
/// default — a missing key on an older install keeps the automatic explanation,
/// and only an explicit `false` reveals the manual "Explain translation" button.
abstract final class HowToSayAutoExplainController {
  static final ValueNotifier<bool> enabled = ValueNotifier(true);

  static void setFromConfig(Object? value) =>
      enabled.value = value is bool ? value : true;
}

abstract final class AppTheme {
  static ThemePreset get defaultPreset => _preset(kDefaultThemePresetId);

  static ColorScheme get colorScheme => lightColorScheme;

  static ColorScheme get lightColorScheme =>
      schemeFor(defaultPreset, Brightness.light);

  static ColorScheme get darkColorScheme =>
      schemeFor(defaultPreset, Brightness.dark);

  static ThemeData get light => themeFor(defaultPreset, ThemeMode.light);

  static ThemeData get dark => themeFor(defaultPreset, ThemeMode.dark);

  static ThemeData themeFor(ThemePreset preset, ThemeMode mode) {
    final brightness = mode == ThemeMode.dark
        ? Brightness.dark
        : Brightness.light;
    final palette = preset.paletteFor(brightness);
    return _build(
      scheme: schemeFor(preset, brightness),
      palette: palette,
      semanticColors: AppSemanticColors.fromPalette(palette, brightness),
    );
  }

  static ColorScheme schemeFor(ThemePreset preset, Brightness brightness) {
    final p = preset.paletteFor(brightness);
    return ColorScheme.fromSeed(
      seedColor: p.primary,
      brightness: brightness,
    ).copyWith(
      primary: p.primary,
      onPrimary: p.onAccent,
      primaryContainer: _container(p.primary, p.surface, brightness),
      onPrimaryContainer: p.ink,
      secondary: p.secondary,
      onSecondary: p.onAccent,
      secondaryContainer: _container(p.secondary, p.surface, brightness),
      onSecondaryContainer: p.ink,
      tertiary: p.tertiary,
      onTertiary: p.onAccent,
      tertiaryContainer: _container(p.tertiary, p.surface, brightness),
      onTertiaryContainer: p.ink,
      error: p.error,
      onError: p.onAccent,
      errorContainer: _container(p.error, p.surface, brightness),
      onErrorContainer: p.ink,
      surface: p.surface,
      onSurface: p.ink,
      onSurfaceVariant: p.inkSecondary,
      outline: p.inkMuted,
      outlineVariant: p.line,
      shadow: p.shadow,
      scrim: brightness == Brightness.light
          ? const Color(0x660F2231)
          : const Color(0x99000000),
      inverseSurface: p.ink,
      onInverseSurface: p.surface,
      inversePrimary: p.primary,
      surfaceDim: brightness == Brightness.light ? p.surfaceSoft : p.canvas,
      surfaceBright: brightness == Brightness.light
          ? p.surface
          : p.surfaceRaised,
      surfaceContainerLowest: p.surface,
      surfaceContainerLow: p.canvas,
      surfaceContainer: p.surfaceSoft,
      surfaceContainerHigh: p.surfaceRaised,
      surfaceContainerHighest: p.surfaceRaised,
    );
  }

  static ThemeData _build({
    required ColorScheme scheme,
    required AppPalette palette,
    required AppSemanticColors semanticColors,
  }) {
    final baseText = GoogleFonts.interTextTheme();
    final text = baseText.copyWith(
      displayLarge: baseText.displayLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        height: 1.18,
      ),
      displayMedium: baseText.displayMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        height: 1.2,
      ),
      displaySmall: baseText.displaySmall?.copyWith(
        color: scheme.onSurface,
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.25,
      ),
      headlineLarge: baseText.headlineLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      headlineMedium: baseText.headlineMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 21,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      headlineSmall: baseText.headlineSmall?.copyWith(
        color: scheme.onSurface,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        height: 1.35,
      ),
      titleLarge: baseText.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        height: 1.35,
      ),
      titleMedium: baseText.titleMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      titleSmall: baseText.titleSmall?.copyWith(
        color: scheme.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      bodyLarge: baseText.bodyLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 16,
        height: 1.5,
      ),
      bodyMedium: baseText.bodyMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 15,
        height: 1.45,
      ),
      bodySmall: baseText.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontSize: 13,
        height: 1.4,
      ),
      labelLarge: baseText.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.05,
      ),
      labelMedium: baseText.labelMedium?.copyWith(
        color: scheme.onSurface,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      labelSmall: baseText.labelSmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[semanticColors],
      scaffoldBackgroundColor: palette.canvas,
      fontFamily: GoogleFonts.inter().fontFamily,
      textTheme: text,
      splashFactory: InkRipple.splashFactory,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: scheme.shadow.withValues(alpha: 0.12),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: scheme.surfaceContainerHigh,
          disabledForegroundColor: scheme.onSurfaceVariant,
          minimumSize: const Size(48, 44),
          // Ceiling for buttons with loose width constraints. Tight parents
          // (stretched Columns, `SizedBox(width: double.infinity)`) still win,
          // so those call sites use [WideAction] instead.
          maximumSize: const Size(kButtonMaxWidth, double.infinity),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          shape: controlShape,
          textStyle: text.labelLarge,
          elevation: 0,
          animationDuration: AppMotion.quick,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(48, 44),
          maximumSize: const Size(kButtonMaxWidth, double.infinity),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          shape: controlShape,
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: text.labelLarge,
          animationDuration: AppMotion.quick,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(44, 40),
          maximumSize: const Size(kButtonMaxWidth, double.infinity),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: controlShape,
          textStyle: text.labelLarge,
          animationDuration: AppMotion.quick,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          backgroundColor: scheme.surfaceContainerLow,
          foregroundColor: scheme.primary,
          disabledBackgroundColor: scheme.surfaceContainerLow,
          disabledForegroundColor: scheme.onSurfaceVariant.withValues(
            alpha: 0.55,
          ),
          minimumSize: const Size.square(44),
          padding: const EdgeInsets.all(10),
          shape: controlShape,
        ).copyWith(animationDuration: AppMotion.quick),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        labelStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
      ),
      listTileTheme: ListTileThemeData(
        // Dense rows keep a long list of choices on one screen. Text style is
        // untouched; only the empty padding around each row is trimmed. A
        // two-line row still grows to fit its text — this is only the floor.
        visualDensity: VisualDensity.compact,
        minTileHeight: 48,
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        selectedColor: scheme.primary,
        selectedTileColor: scheme.primaryContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
        minLeadingWidth: 40,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.onPrimary;
          return scheme.onSurfaceVariant;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return scheme.surfaceContainerHigh;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return scheme.outline;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerLow,
        ),
        checkColor: WidgetStatePropertyAll(scheme.onPrimary),
        side: BorderSide(color: scheme.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHigh,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.12),
        valueIndicatorColor: scheme.inverseSurface,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: scheme.shadow.withValues(alpha: 0.24),
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.feature),
        ),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        textStyle: text.bodyMedium,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: scheme.shadow.withValues(alpha: 0.24),
        elevation: 3,
        scrimColor: scheme.scrim,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
            right: Radius.circular(AppRadii.feature),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHigh,
        circularTrackColor: scheme.surfaceContainerHigh,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: scheme.primary,
        selectionColor: scheme.primary.withValues(alpha: 0.24),
        selectionHandleColor: scheme.primary,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 550),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(AppRadii.compact),
        ),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
      ),
    );
  }
}

/// A primary action that stays a control instead of becoming a full-width
/// banner. Use this instead of `SizedBox(width: double.infinity, child: Button)`:
/// the button gets a comfortable, bounded width on wide windows and still fills
/// the available width on a phone.
///
/// `ButtonStyle.maximumSize` alone cannot do this — a stretched Column or an
/// infinite-width SizedBox gives the button tight constraints that win over the
/// style. The cap has to be applied by the parent.
class WideAction extends StatelessWidget {
  const WideAction({super.key, required this.child, this.height});

  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kButtonMaxWidth),
        child: SizedBox(width: double.infinity, height: height, child: child),
      ),
    );
  }
}

/// A centered content rail for settings/forms: full width on small windows,
/// capped on desktop so labels and fields do not stretch into unreadable lines.
class SettingsPageFrame extends StatelessWidget {
  const SettingsPageFrame({
    super.key,
    required this.child,
    this.maxWidth = 800,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
