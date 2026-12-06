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
  // iOS "grouped background" grey: white cards read as a clean layer on it.
  static const Color softWhite = Color(0xFFF2F2F7);
  static const Color white = Color(0xFFFFFFFF);
  static const Color darkText = Color(0xFF1F2933);
  // Darkened from 0xFF6B7785 (4.10:1 on softWhite — fails WCAG AA 4.5:1).
  // 0xFF54606D measures 5.77:1 on softWhite / 6.42:1 on white — verified via
  // the WCAG relative-luminance formula, not estimated. Same hue family, just
  // darker; no call site needs to change since the constant name is unchanged.
  static const Color mutedText = Color(0xFF54606D);
  static const Color placeholder = Color(0xFFB4BDC6);
  static const Color border = Color(0xFFDCE1E6);
  // iOS-style separator (hairline) and a second accent for tinted icon tiles.
  static const Color hairline = Color(0x293C3C43);
  static const Color accentAmber = Color(0xFFC77700);

  // --- Shadows ----------------------------------------------------------
  // Flat soft card shadow matching the reference mockups. Replaces the old
  // double neumorphic shadow (2026-10-09 reskin); the constant name is kept
  // stable so the 14 call sites need no change.
  // Cards sit flat on the grey page. This is a 0.5 px outline, not a shadow
  // (blur 0): it keeps the edge of a white card readable on the grey page for
  // every existing call site without lifting it. Only overlays (dialogs,
  // sheets) are elevated; a shadow on every card elevates nothing.
  static const List<BoxShadow> neumorphicShadow = [
    BoxShadow(color: Color(0x293C3C43), blurRadius: 0, spreadRadius: 0.5),
  ];

  /// Hairline outline for flat white cards on the grey page background.
  static Border get cardBorder => Border.all(color: hairline, width: 0.5);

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
      labelStyle: const TextStyle(color: mutedText, fontSize: 16),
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
        seedColor: refTeal,
        primary: refTeal,
        surface: white,
        error: coralRedDark,
      ),
      scaffoldBackgroundColor: softWhite,
      fontFamily: 'Roboto',
    );
    const pillRadius = 16.0;
    return base.copyWith(
      // Larger default body text: this app is used by elderly people.
      // Keep .apply() AFTER .copyWith() (and set color explicitly) so M3
      // TextField (bodyLarge) and DefaultTextStyle (bodyMedium) never lose
      // darkText and fall back to white text on white input boxes.
      textTheme: base.textTheme
          .copyWith(
            bodyLarge: base.textTheme.bodyLarge
                ?.copyWith(fontSize: 18, height: 1.35, color: darkText),
            bodyMedium: base.textTheme.bodyMedium
                ?.copyWith(fontSize: 17, height: 1.35, color: darkText),
            labelLarge: base.textTheme.labelLarge?.copyWith(
                fontSize: 18, fontWeight: FontWeight.w600, color: darkText),
          )
          .apply(bodyColor: darkText, displayColor: darkText),
      // iOS look: light bar, centered bold title, chevron back button. The bar
      // is the same colour as the page so content, not chrome, carries weight.
      appBarTheme: const AppBarTheme(
        backgroundColor: softWhite,
        foregroundColor: darkText,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        toolbarHeight: 64,
        titleTextStyle: TextStyle(
            fontSize: 22, fontWeight: FontWeight.w700, color: darkText),
        iconTheme: IconThemeData(color: refTeal, size: 28),
        actionsIconTheme: IconThemeData(color: refTeal, size: 28),
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) =>
            const Icon(Icons.arrow_back_ios_new_rounded, size: 26),
      ),
      // Swipe-back and the iOS slide transition on Android.
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: refTeal,
          foregroundColor: white,
          disabledBackgroundColor: placeholder,
          elevation: 0,
          // NFR-04 accessibility: large target for elderly users.
          minimumSize: const Size(64, 60),
          textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(pillRadius)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: refTeal,
          foregroundColor: white,
          minimumSize: const Size(64, 60),
          textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(pillRadius)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: refTeal,
          minimumSize: const Size(64, 60),
          side: const BorderSide(color: refTeal, width: 1.5),
          textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(pillRadius)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: refTeal,
          minimumSize: const Size(64, 56),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        titleTextStyle: const TextStyle(
            fontSize: 24, fontWeight: FontWeight.w700, color: darkText),
        contentTextStyle:
            const TextStyle(fontSize: 19, height: 1.4, color: darkText),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        clipBehavior: Clip.antiAlias,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1C1C1E),
        contentTextStyle: const TextStyle(fontSize: 17, color: white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      ),
      cardTheme: CardThemeData(
        color: white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      dividerTheme:
          const DividerThemeData(color: hairline, thickness: 0.5, space: 0.5),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(white),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? refTeal : const Color(0xFFD1D1D6)),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}
