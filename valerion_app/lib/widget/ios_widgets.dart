import 'package:flutter/material.dart';

import '../config/theme.dart';

/// Shared iOS-style building blocks. Large by design: this app is used by
/// elderly people, so rows are >= 80 dp tall, text starts at 16 sp and every
/// tap target is well above the 48 dp floor (NFR-04).

/// Rounded-square icon tile with a tinted background, as in iOS Settings.
class TintedIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;

  const TintedIcon({
    super.key,
    required this.icon,
    this.color = ValerionTheme.refTeal,
    this.size = 52,
    this.iconSize = 28,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}

/// White rounded card that stacks [children] with hairline separators, like an
/// iOS grouped list.
class GroupedSection extends StatelessWidget {
  final List<Widget> children;
  final double separatorIndent;

  const GroupedSection({
    super.key,
    required this.children,
    this.separatorIndent = 92,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i < children.length - 1) {
        rows.add(Divider(indent: separatorIndent));
      }
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(24),
        border: ValerionTheme.cardBorder,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

/// One row of a [GroupedSection]: tinted icon, title, optional subtitle and a
/// trailing widget (defaults to a chevron when [onTap] is set).
class GroupedRow extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const GroupedRow({
    super.key,
    required this.icon,
    required this.title,
    this.tint = ValerionTheme.refTeal,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final end = trailing ??
        (onTap != null
            ? const Icon(Icons.chevron_right_rounded,
                size: 32, color: ValerionTheme.placeholder)
            : null);
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 84),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                TintedIcon(icon: icon, color: tint),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: ValerionTheme.darkText)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!,
                            style: const TextStyle(
                                fontSize: 16,
                                height: 1.3,
                                color: ValerionTheme.mutedText)),
                      ],
                    ],
                  ),
                ),
                if (end != null) ...[const SizedBox(width: 12), end],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// iOS "large title" header for tabs that have no AppBar: a bold 34 sp title on
/// the page background, with an optional [badge] beside it and an optional
/// [trailing] action at the far end.
class LargeTitleHeader extends StatelessWidget {
  final String title;
  final Widget? badge;
  final Widget? trailing;

  const LargeTitleHeader({
    super.key,
    required this.title,
    this.badge,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: ValerionTheme.darkText,
                    ),
                  ),
                ),
                if (badge != null) ...[const SizedBox(width: 10), badge!],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A [Switch] enlarged for easier tapping.
class ValerionSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const ValerionSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: 1.25,
      child: Switch(value: value, onChanged: onChanged),
    );
  }
}

enum DialogActionKind { primary, danger, secondary }

/// Full-width, 60 dp tall dialog action. Stacked vertically in
/// [ValerionDialog] so each choice is a large, separate target.
class DialogActionButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final DialogActionKind kind;

  const DialogActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = DialogActionKind.primary,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    switch (kind) {
      case DialogActionKind.primary:
        bg = ValerionTheme.refTeal;
        fg = Colors.white;
      case DialogActionKind.danger:
        bg = ValerionTheme.refCoralDeep;
        fg = Colors.white;
      case DialogActionKind.secondary:
        bg = ValerionTheme.refTeal.withValues(alpha: 0.10);
        fg = ValerionTheme.refTeal;
    }
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: double.infinity,
        height: 60,
        child: Material(
          color: enabled ? bg : ValerionTheme.placeholder,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(16),
            child: Center(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w700, color: fg)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Left-pointing back arrow for the top-left corner of full-screen pages that
/// have no AppBar. 56 dp target, same chevron the AppBar back button uses.
class PageBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  const PageBackButton({super.key, this.onPressed});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Kembali',
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      iconSize: 28,
      style: IconButton.styleFrom(minimumSize: const Size(56, 56)),
      icon: const Icon(Icons.arrow_back_ios_new_rounded,
          color: ValerionTheme.refTeal),
    );
  }
}

/// Full-screen, single-purpose page: optional tinted icon, centered title and
/// message, then stacked full-width actions pinned to the bottom. Used instead
/// of a floating dialog on a dimmed background, which is visually busy and
/// disorienting for elderly users: here the screen holds exactly one question
/// and its answers, with nothing behind it.
class ValerionPage extends StatelessWidget {
  final IconData? icon;
  final Color iconColor;
  final String title;
  final String? message;
  final Widget? body;
  final List<Widget> actions;

  const ValerionPage({
    super.key,
    this.icon,
    this.iconColor = ValerionTheme.refTeal,
    required this.title,
    this.message,
    this.body,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 24, 24),
          child: Column(
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: PageBackButton(),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(left: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          TintedIcon(
                              icon: icon!,
                              color: iconColor,
                              size: 96,
                              iconSize: 52),
                          const SizedBox(height: 24),
                        ],
                        Text(title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 32,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                                color: ValerionTheme.darkText)),
                        if (message != null) ...[
                          const SizedBox(height: 12),
                          Text(message!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 21,
                                  height: 1.4,
                                  color: ValerionTheme.mutedText)),
                        ],
                        if (body != null) ...[
                          const SizedBox(height: 20),
                          body!,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: actions[i],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pushes [builder] as a full-screen page that slides up from the bottom.
Future<T?> showValerionPage<T>(BuildContext context, WidgetBuilder builder) {
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(fullscreenDialog: true, builder: builder),
  );
}

/// Yes/no confirmation shown as a [ValerionPage]. Resolves to `true` on the
/// confirm action, `false` on cancel, `null` if the system Back is used.
Future<bool?> showValerionConfirm(
  BuildContext context, {
  required String title,
  String? message,
  IconData? icon,
  Color iconColor = ValerionTheme.refTeal,
  required String confirmLabel,
  String cancelLabel = 'BATAL',
  bool destructive = false,
}) {
  return showValerionPage<bool>(
    context,
    (ctx) => ValerionPage(
      icon: icon,
      iconColor: iconColor,
      title: title,
      message: message,
      actions: [
        DialogActionButton(
          label: confirmLabel,
          kind:
              destructive ? DialogActionKind.danger : DialogActionKind.primary,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
        DialogActionButton(
          label: cancelLabel,
          kind: DialogActionKind.secondary,
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
      ],
    ),
  );
}