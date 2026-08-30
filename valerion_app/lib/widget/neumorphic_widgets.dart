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
