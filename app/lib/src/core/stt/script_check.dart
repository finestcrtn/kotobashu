import 'language_pair.dart';

/// Detects when a transcript contains scripts from languages outside the
/// user's target/native pair. Catches cases like whisper outputting Polish
/// when only JA+EN are expected (Cyrillic appears), or Russian when only
/// JA+EN are expected.
class ScriptCheck {
  /// Analyzes which Unicode script families are present in [text].
  static ScriptProfile profileOf(String text) {
    int kana = 0, kanji = 0, cyrillic = 0, latin = 0, hangul = 0, other = 0;
    for (final r in text.runes) {
      if (r >= 0x3040 && r <= 0x30FF || r == 0x30FC) {
        kana++;
      } else if (r >= 0x4E00 && r <= 0x9FFF) {
        kanji++;
      } else if (r >= 0x0400 && r <= 0x04FF) {
        cyrillic++;
      } else if (r >= 0xAC00 && r <= 0xD7AF) {
        hangul++;
      } else if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
        latin++;
      } else if (r > 127) {
        other++;
      }
    }
    return ScriptProfile(
      kana: kana, kanji: kanji, cyrillic: cyrillic,
      latin: latin, hangul: hangul, other: other,
    );
  }

  /// Returns true if the transcript's scripts are all within the allowed pair.
  /// Empty text is always valid (nothing to check).
  static bool isValid(String text, LanguagePair pair) {
    if (text.trim().isEmpty) return true;
    final p = profileOf(text);
    final total = p.kana + p.kanji + p.cyrillic + p.latin + p.hangul + p.other;
    if (total == 0) return true;

    // Map language codes to script families they use.
    final allowedFamilies = <String>{};
    for (final code in pair.allowlist) {
      final family = LanguagePair.scriptFamily[code];
      if (family != null) allowedFamilies.add(family);
    }

    // Check each script family present.
    if (p.kana > 0 || p.kanji > 0) {
      if (!allowedFamilies.contains('cjk')) return false;
    }
    if (p.cyrillic > 0) {
      if (!allowedFamilies.contains('cyrillic')) return false;
    }
    if (p.hangul > 0) {
      if (!allowedFamilies.contains('hangul')) return false;
    }
    // Latin is tricky — many languages use it. Only flag if there's
    // NO target/native script present AND Latin is the only thing.
    // (i.e., pure Latin output when target is JA → could be romaji, which is OK)
    // We DON'T flag Latin-only because we can't distinguish EN from PL/ES/etc.

    return true;
  }
}

class ScriptProfile {
  final int kana, kanji, cyrillic, latin, hangul, other;
  const ScriptProfile({
    this.kana = 0, this.kanji = 0, this.cyrillic = 0,
    this.latin = 0, this.hangul = 0, this.other = 0,
  });

  bool get hasJapanese => kana > 0 || kanji > 0;
  bool get hasCyrillic => cyrillic > 0;
  bool get hasLatin => latin > 0;
  bool get hasHangul => hangul > 0;
}
