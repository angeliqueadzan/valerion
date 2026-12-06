import 'package:flutter/material.dart';

import '../config/theme.dart';
import 'neumorphic_widgets.dart';

/// One destination of [GuardianNavBar].
class GuardianNavBarItem {
  final IconData icon;
  final String label;
  const GuardianNavBarItem({required this.icon, required this.label});
}

/// Guardian bottom navigation (item 2). Extracted from the dashboard's
/// private `_NavItem` row so the FR-08 unread badge and the tab callbacks are
/// unit-testable: [unreadBadgeCount] renders a red count pill on
/// [badgeTabIndex] when > 0, and every tap reports its index via
/// [onTabSelected].
class GuardianNavBar extends StatelessWidget {
  final int currentIndex;
  final List<GuardianNavBarItem> items;
  final ValueChanged<int> onTabSelected;

  /// Unread inbox count feeding the badge pill (FR-08; server unread_count of
  /// stored events only — derived missed doses never raise it).
  final int unreadBadgeCount;

  /// Which item index carries the unread badge (the inbox tab).
  final int badgeTabIndex;

  const GuardianNavBar({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.onTabSelected,
    this.unreadBadgeCount = 0,
    this.badgeTabIndex = 2,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: ValerionTheme.white,
        border: Border(
            top: BorderSide(color: ValerionTheme.hairline, width: 0.5)),
      ),
      padding: const EdgeInsets.only(bottom: 12, top: 6),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: GuardianNavItem(
                icon: items[i].icon,
                label: items[i].label,
                isActive: currentIndex == i,
                badgeCount: i == badgeTabIndex ? unreadBadgeCount : 0,
                onTap: () => onTabSelected(i),
              ),
            ),
        ],
      ),
    );
  }
}

class GuardianNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final int badgeCount;
  final VoidCallback onTap;

  const GuardianNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.isActive,
    required this.badgeCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactileTap(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon,
                    size: 30,
                    color: isActive
                        ? ValerionTheme.refTeal
                        : ValerionTheme.mutedText),
                if (badgeCount > 0)
                  Positioned(
                    top: -6,
                    right: -10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      constraints:
                          const BoxConstraints(minWidth: 18, minHeight: 18),
                      decoration: BoxDecoration(
                        color: ValerionTheme.coralRed,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Center(
                        child: Text(
                          badgeCount > 9 ? '9+' : '$badgeCount',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.white),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight:
                        isActive ? FontWeight.w700 : FontWeight.w500,
                    color: isActive
                        ? ValerionTheme.refTeal
                        : ValerionTheme.mutedText)),
          ],
        ),
      ),
    );
  }
}
