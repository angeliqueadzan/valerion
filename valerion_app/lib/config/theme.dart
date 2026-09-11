import 'package:flutter/material.dart';

/// ValerionTheme is the single source of truth for colours, shadows and the
/// shared neumorphic input decoration. Every token here is referenced by the
/// recovered screens (dashboard, activity, notification, profile, pairing,
/// health form, saved locations) — keep names stable.
///
/// Visual reference: code/UI (Next.js / v0). This is a reconstruction of the
/// lost theme.dart; nudge the exact hex values to match the reference if a
/// screen looks off, but do not rename the constants.
class ValerionTheme {
  ValerionTheme._();

  // --- Brand palette --------------------------------------------------------
  static const Color deepTeal = Color(0xFF0E7C7B);
  static const Color deepTealLight = Color(0xFF14A3A1);
  static const Color deepTealDark = Color(0xFF0A5A59);

  static const Color coralRed = Color(0xFFE5484D);
  static const Color coralRedLight = Color(0xFFF16A6E);
  static const Color coralRedDark = Color(0xFFC13B3F);

  static const Color sageGreen = Color(0xFF4C9A76);
  static const Color warningYellow = Color(0xFFE0A50E);

  // --- Neutrals -----------------------------------------------------------
  static const Color softWhite = Color(0xFFF1F3F5);
  static const Color white = Color(0xFFFFFFFF);
  static const Color darkText = Color(0xFF1F2933);
  // Darkened from 0xFF6B7785 (4.10:1 on softWhite — fails WCAG AA 4.5:1).
  // 0xFF54606D measures 5.77:1 on softWhite / 6.42:1 on white — verified via
  // the WCAG relative-luminance formula, not estimated. Same hue family, just
  // darker; no call site needs to change since the constant name is unchanged.
  static const Color mutedText = Color(0xFF54606D);
  static const Color placeholder = Color(0xFFB4BDC6);
  static const Color border = Color(0xFFDCE1E6);

  // --- Shadows ----------------------------------------------------------
  /// Raised neumorphic card / button shadow.
  static const List<BoxShadow> neumorphicShadow = [
    BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(4, 4)),
    BoxShadow(color: Color(0xFFFFFFFF), blurRadius: 12, offset: Offset(-4, -4)),
  ];

  /// Pressed / inset neumorphic field shadow.
  static const List<BoxShadow> neumorphicInsetShadow = [
    BoxShadow(color: Color(0x1F000000), blurRadius: 6, offset: Offset(2, 2)),
    BoxShadow(color: Color(0xFFFFFFFF), blurRadius: 6, offset: Offset(-2, -2)),
  ];

  // --- Shared input decoration ------------------------------------------
  static InputDecoration neumorphicInput({String? hintText, String? labelText}) {
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      filled: true,
      fillColor: softWhite,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: deepTeal, width: 2),
      ),
    );
  }

  /// App-wide ThemeData.
  static ThemeData get theme {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: deepTeal,
        primary: deepTeal,
        error: coralRed,
      ),
      scaffoldBackgroundColor: softWhite,
      fontFamily: 'Roboto',
    );
    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: deepTeal,
        foregroundColor: white,
        elevation: 0,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: deepTeal,
          foregroundColor: white,
          // NFR-04 accessibility: comfortable minimum target for elderly users.
          minimumSize: const Size(64, 52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    );
  }
}
