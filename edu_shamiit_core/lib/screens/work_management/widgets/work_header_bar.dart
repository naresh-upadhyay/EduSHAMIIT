import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import '../../../utils/nav_helper.dart';

class WorkHeaderBar extends StatelessWidget {
  final VoidCallback onCreateWorkItem;
  final Function(String type)? onCreateSpecificType;
  final VoidCallback? onMoreOptions;
  final bool canCreate;
  final String? titleOverride;
  final String? subtitleOverride;

  const WorkHeaderBar({
    super.key,
    required this.onCreateWorkItem,
    this.onCreateSpecificType,
    this.onMoreOptions,
    this.canCreate = true,
    this.titleOverride,
    this.subtitleOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;
        final isUltraNarrow = constraints.maxWidth < 450;
        final shellBar = hasShellTopBar(context);

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isMobile ? 14 : 24,
            vertical: shellBar ? 10 : (isMobile ? 12 : 16),
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF13182C) : Colors.white,
            border: Border(
              bottom: BorderSide(
                color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (!shellBar) ...[
                // Icon
                Container(
                  width: isMobile ? 36 : 42,
                  height: isMobile ? 36 : 42,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.layers_rounded,
                    color: Colors.white,
                    size: isMobile ? 20 : 24,
                  ),
                ),
                SizedBox(width: isMobile ? 10 : 14),
              ],

              // Title & Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!shellBar)
                      Text(
                        titleOverride ?? 'Work Management',
                        style: TextStyle(
                          fontSize: isMobile ? 16 : 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                          letterSpacing: -0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (!isUltraNarrow || shellBar) ...[
                      if (!shellBar) const SizedBox(height: 2),
                      Text(
                        subtitleOverride ?? 'Plan, assign, track and manage all types of work across the institute.',
                        style: TextStyle(
                          fontSize: isMobile ? 11.5 : 13,
                          fontWeight: FontWeight.w400,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // "+ Create Work Item" Dropdown Button
              if (canCreate) ...[
                PopupMenuButton<String>(
                tooltip: 'Create Work Item',
                onSelected: (val) {
                  if (onCreateSpecificType != null) {
                    onCreateSpecificType!(val);
                  } else {
                    onCreateWorkItem();
                  }
                },
                offset: const Offset(0, 42),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                itemBuilder: (ctx) => [
                  const PopupMenuItem(
                    value: 'TASK',
                    child: Row(
                      children: [
                        Icon(Icons.assignment_outlined, size: 18, color: Color(0xFF3B82F6)),
                        SizedBox(width: 10),
                        Text('New Task', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'STORY',
                    child: Row(
                      children: [
                        Icon(Icons.auto_stories_outlined, size: 18, color: Color(0xFF8B5CF6)),
                        SizedBox(width: 10),
                        Text('New Story', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'BUG',
                    child: Row(
                      children: [
                        Icon(Icons.bug_report_outlined, size: 18, color: Color(0xFFEF4444)),
                        SizedBox(width: 10),
                        Text('Report Bug', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'EPIC',
                    child: Row(
                      children: [
                        Icon(Icons.military_tech_outlined, size: 18, color: Color(0xFFEC4899)),
                        SizedBox(width: 10),
                        Text('New Epic', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  if (!ApiService.isPlatformMode) ...[
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'HOMEWORK',
                      child: Row(
                        children: [
                          Icon(Icons.school_outlined, size: 18, color: Color(0xFF10B981)),
                          SizedBox(width: 10),
                          Text('New Homework', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ],
                child: Container(
                  height: 38,
                  padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 16),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.add, color: Colors.white, size: 18),
                      if (!isUltraNarrow) ...[
                        const SizedBox(width: 6),
                        Text(
                          isMobile ? 'Create' : 'Create Work Item',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 18),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ],

              // Options Button
              Container(
                height: 38,
                width: 38,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF13182C) : Colors.white,
                  border: Border.all(
                    color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: IconButton(
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  onPressed: onMoreOptions ?? () {},
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
