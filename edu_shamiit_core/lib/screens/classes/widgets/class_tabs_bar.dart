import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/permission_provider.dart';
import '../../../utils/tab_url_sync.dart';
import '../providers/class_provider.dart';

class ClassTabsBar extends ConsumerWidget {
  const ClassTabsBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(classProvider);
    final notifier = ref.read(classProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final perm = ref.watch(permissionProvider);
    final allTabs = [
      {
        'idx': 0,
        'label': 'Classes',
        'count': state.stats.totalClasses,
        'icon': Icons.class_outlined,
        'perm': 'classes.screen.main.tab.classes.view',
      },
      {
        'idx': 1,
        'label': 'Sections',
        'count': state.stats.totalSections,
        'icon': Icons.grid_view_rounded,
        'perm': 'classes.screen.main.tab.sections.view',
      },
      {
        'idx': 2,
        'label': 'Subjects',
        'count': state.stats.totalSubjects,
        'icon': Icons.menu_book_rounded,
        'perm': 'classes.screen.main.tab.subjects.view',
      },
    ];
    final tabs = allTabs.where((t) {
      if (!perm.isLoaded || perm.isSystemRoot) return true;
      return perm.canViewTab(t['perm'] as String);
    }).toList();
    if (tabs.isNotEmpty && !tabs.any((t) => t['idx'] == state.activeTab)) {
      final firstIdx = tabs.first['idx'] as int;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.setActiveTab(firstIdx);
        updateTabUrl('/admin/classes', firstIdx);
      });
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;
        return Container(
          width: double.infinity,
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 14 : 24,
            vertical: isMobile ? 10 : 12,
          ),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF1E293B).withValues(alpha: 0.5)
                : const Color(0xFFF8FAFC),
            border: Border(
              bottom: BorderSide(
                color:
                    isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
              ),
            ),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color:
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: tabs.map((t) {
                  final index = t['idx'] as int;
                  final isSelected = state.activeTab == index;

                  return InkWell(
                    onTap: () {
                      notifier.setActiveTab(index);
                      updateTabUrl('/admin/classes', index);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobile ? 12 : 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark ? Theme.of(context).colorScheme.primary : Colors.white)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                )
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            t['icon'] as IconData,
                            size: 16,
                            color: isSelected
                                ? (isDark
                                    ? Colors.white
                                    : Theme.of(context).colorScheme.primary)
                                : (isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            t['label'] as String,
                            style: TextStyle(
                              fontSize: isMobile ? 12 : 13,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? (isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A))
                                  : (isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (isDark
                                      ? Colors.white.withValues(alpha: 0.2)
                                      : const Color(0xFFEEF2FF))
                                  : (isDark
                                      ? const Color(0xFF1E293B)
                                      : const Color(0xFFE2E8F0)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${t['count']}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isSelected
                                    ? (isDark
                                        ? Colors.white
                                        : Theme.of(context).colorScheme.primary)
                                    : (isDark
                                        ? const Color(0xFF94A3B8)
                                        : const Color(0xFF64748B)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      );
      },
    );
  }
}
