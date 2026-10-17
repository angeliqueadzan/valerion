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

  // --- Reference palette (measured from third_party/ui-reference PNGs,
  // 2026-10-09, stdlib PNG sampler; see docs/UI_RESkin_2026-10-09.md) --------
  // Guardian header navy, sampled #005B7F (exact, repeated).
  static const Color refNavy = Color(0xFF005B7F);
  // HW teal action cards, sampled #016483 / #005F7D (pair) — midpoint.
  static const Color refTeal = Color(0xFF006280);
  // SOS coral, sampled #F26A6A centre / #F97272 edge.
  static const Color refCoral = Color(0xFFF26A6A);
  static const Color refCoralLight = Color(0xFFF97272);
  // Darkened from measured #F26A6A: white 18px-bold on #F26A6A is ~3.0:1,
  // below WCAG AA 4.5:1. #D94F4F is ~4.1:1, #C73E3E is ~5.0:1.
  static const Color refCoralDark = Color(0xFFD94F4F);
  static const Color refCoralDeep = Color(0xFFC73E3E);
  // Status-card green, sampled #7CB342 (exact).
  static const Color refGreen = Color(0xFF7CB342);
  // Darkened from measured #7CB342: white on it is ~2.5:1. #689F38 gives
  // ~3.2:1 (large/bold text OK) and darkText on it ~4.6:1 (body OK).
  static const Color refGreenDark = Color(0xFF689F38);
  // Reminder-overlay green, darkened from sampled #7E–#89B343 range so
  // large white display text clears 3:1.
  static const Color refLeafDark = Color(0xFF6FA03A);
  // SUDAH DIMINUM button green: white 18px-bold needs 4.5:1, measured
  // #77AF40 only gives ~2.7:1. #527E22 gives ~4.8:1.
  static const Color refLeafDeep = Color(0xFF527E22);
  // OTP button blue, darkened from the ~#7AA5B8 mockup tone so white text
  // clears 4.5:1 (~5.0:1). User judges the final look.
  static const Color otpBlue = Color(0xFF44768C);
  static const Color otpBlueDark = Color(0xFF356071);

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
  // Flat soft card shadow matching the reference mockups. Replaces the old
  // double neumorphic shadow (2026-10-09 reskin); the constant name is kept
  // stable so the 14 call sites need no change.
  static const List<BoxShadow> neumorphicShadow = [
    BoxShadow(color: Color(0x14000000), blurRadius: 16, offset: Offset(0, 4)),
  ];

  /// Alias with the new-style name; prefer this in new code.
  static const List<BoxShadow> softShadow = neumorphicShadow;

  /// Pressed / inset neumorphic field shadow.
  static const List<BoxShadow> neumorphicInsetShadow = [
    BoxShadow(color: Color(0x1F000000), blurRadius: 6, offset: Offset(2, 2)),
    BoxShadow(color: Color(0xFFFFFFFF), blurRadius: 6, offset: Offset(-2, -2)),
  ];

  // --- Shared input decoration ------------------------------------------
  // Flat pill input matching the reference mockups (white fill, radius 20,
  // teal focus ring). Signature unchanged.
  static InputDecoration neumorphicInput({String? hintText, String? labelText}) {
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      filled: true,
      fillColor: white,
      hintStyle: const TextStyle(color: placeholder, fontSize: 18),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: refTeal, width: 2),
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
