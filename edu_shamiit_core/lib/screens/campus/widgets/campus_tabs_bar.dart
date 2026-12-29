import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/permission_provider.dart';

class CampusTabsBar extends ConsumerWidget {
  final int activeIndex;
  final ValueChanged<int> onTabSelected;
  final bool isKpisVisible;
  final VoidCallback? onToggleKpis;

  static const List<String> tabs = [
    'Buildings & Rooms',
    'Facilities',
    'Space Booking',
    'Maintenance',
    'Safety & Compliance',
    'Device Management & Control',
    'Utilities & Services',
    'Reports',
  ];

  static const List<String> tabPermKeys = [
    'campus.screen.main.tab.buildings_rooms.view',
    'campus.screen.main.tab.facilities.view',
    'campus.screen.main.tab.space_booking.view',
    'campus.screen.main.tab.maintenance.view',
    'campus.screen.main.tab.safety_compliance.view',
    'campus.screen.main.tab.device_management.view',
    'campus.screen.main.tab.utilities.view',
    'campus.screen.main.tab.reports.view',
  ];

  const CampusTabsBar({
    super.key,
    required this.activeIndex,
    required this.onTabSelected,
    this.isKpisVisible = true,
    this.onToggleKpis,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.colorScheme.primary;
    final perm = ref.watch(permissionProvider);
    final allowed = [
      for (int i = 0; i < tabs.length; i++)
        if (!perm.isLoaded || perm.isSystemRoot || perm.canViewTab(tabPermKeys[i])) i,
    ];
    final safeAllowed = allowed.isEmpty ? [0] : allowed;
    if (!safeAllowed.contains(activeIndex)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onTabSelected(safeAllowed.first);
      });
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: safeAllowed.map((index) {
                  final isActive = index == activeIndex;
                  return InkWell(
                    onTap: () => onTabSelected(index),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: isActive ? primaryColor : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                      child: Text(
                        tabs[index],
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                          color: isActive
                              ? primaryColor
                              : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          if (onToggleKpis != null)
            Tooltip(
              message: isKpisVisible ? 'Collapse Top Summary Stats' : 'Expand Top Summary Stats',
              child: InkWell(
                onTap: onToggleKpis,
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: isKpisVisible ? primaryColor.withValues(alpha: 0.1) : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isKpisVisible ? primaryColor.withValues(alpha: 0.3) : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isKpisVisible ? Icons.insights_rounded : Icons.insights_outlined,
                        size: 14,
                        color: isKpisVisible ? primaryColor : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Stats',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isKpisVisible ? primaryColor : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
