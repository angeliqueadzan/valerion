import 'package:flutter/material.dart';

import '../config/theme.dart';

/// Full-width gradient CTA used across the recovered screens (pairing, health
/// form, guardian pairing). A null [onPressed] renders it disabled.
class PrimaryGradientButton extends StatelessWidget {
  final String label;
  final double radius;
  final double height;
  final VoidCallback? onPressed;

  const PrimaryGradientButton({
    super.key,
    required this.label,
    this.radius = 16,
    this.height = 56,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(radius),
            child: Ink(
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [ValerionTheme.deepTealLight, ValerionTheme.deepTealDark],
                ),
              ),
              child: Center(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wraps [child] so it responds to a tap/long-press with Material's real
/// ripple + press feedback, without changing the child's own layout or
/// decoration — swap in for a bare `GestureDetector` on anything tappable.
///
/// `GestureDetector` alone gives zero visual confirmation that a tap
/// registered, which matters most for elderly users and most of all on the
/// SOS button: a hesitant re-tap on the one control that must never feel
/// unresponsive is exactly the failure mode to avoid (senior-friendly UI
/// review, reports-history/audit/2026-09-11_23-06_senior-friendly-ui-review.md).
///
/// Pass [borderRadius] for a rounded-rect target, or [customBorder] (e.g.
/// `const CircleBorder()`) for a circular one — same convention
/// [PrimaryGradientButton] already uses one level up. If [child] paints its
/// own `BoxDecoration` (color/shadow), use `Ink` instead of `Container` for
/// it so the decoration renders correctly underneath the ripple instead of
/// hiding it.
class TactileTap extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;

  const TactileTap({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.customBorder,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: customBorder == null ? borderRadius : null,
        customBorder: customBorder,
        child: child,
      ),
    );
  }
}

/// Raised neumorphic tap target wrapping arbitrary [child] content.
class NeumorphicButton extends StatelessWidget {
  final VoidCallback? onTap;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const NeumorphicButton({
    super.key,
    required this.onTap,
    this.radius = 16,
    this.padding = const EdgeInsets.all(16),
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: ValerionTheme.white,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: ValerionTheme.neumorphicShadow,
        ),
        child: child,
      ),
    );
  }
}
