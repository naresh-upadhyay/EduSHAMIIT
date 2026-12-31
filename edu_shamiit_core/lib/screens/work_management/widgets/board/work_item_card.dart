import 'package:flutter/material.dart';
import '../../../../utils/date_formatter.dart';
import '../../models/work_models.dart';

class WorkItemCard extends StatelessWidget {
  final WorkItemModel item;
  final VoidCallback onTap;

  const WorkItemCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  Color _getTypeColor(String type) {
    switch (type.toUpperCase()) {
      case 'STORY':
        return const Color(0xFF8B5CF6);
      case 'BUG':
        return const Color(0xFFEF4444);
      case 'EPIC':
        return const Color(0xFFEC4899);
      case 'HOMEWORK':
      case 'ASSIGNMENT':
        return const Color(0xFF10B981);
      case 'TASK':
      default:
        return const Color(0xFF3B82F6);
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type.toUpperCase()) {
      case 'STORY':
        return Icons.auto_stories_outlined;
      case 'BUG':
        return Icons.bug_report_outlined;
      case 'EPIC':
        return Icons.military_tech_outlined;
      case 'HOMEWORK':
      case 'ASSIGNMENT':
        return Icons.school_outlined;
      case 'TASK':
      default:
        return Icons.assignment_outlined;
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority.toUpperCase()) {
      case 'CRITICAL':
      case 'URGENT':
      case 'HIGH':
        return const Color(0xFFEF4444);
      case 'MEDIUM':
        return const Color(0xFFF59E0B);
      case 'LOW':
      default:
        return const Color(0xFF10B981);
    }
  }

  IconData _getCategoryIcon(String cat) {
    final c = cat.toLowerCase();
    if (c.contains('academic') || c.contains('student')) return Icons.school_outlined;
    if (c.contains('it') || c.contains('portal') || c.contains('tech')) return Icons.computer_outlined;
    if (c.contains('facilities') || c.contains('room')) return Icons.apartment_outlined;
    if (c.contains('exam')) return Icons.quiz_outlined;
    if (c.contains('dept') || c.contains('department')) return Icons.domain_outlined;
    return Icons.folder_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final typeColor = _getTypeColor(item.workType);
    final priorityColor = _getPriorityColor(item.priority);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF13182C) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.03),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top row: Type chip & ID
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: typeColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: typeColor.withValues(alpha: 0.4), width: 1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_getTypeIcon(item.workType), size: 12, color: typeColor),
                      const SizedBox(width: 4),
                      Text(
                        item.workType,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: typeColor,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.itemNumber,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Title
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                height: 1.3,
              ),
            ),
            const SizedBox(height: 12),

            // Category & Assignees
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Category
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_getCategoryIcon(item.category), size: 14, color: const Color(0xFF94A3B8)),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          item.category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Assignee Avatars
                _buildAssigneeAvatars(),
              ],
            ),
            const SizedBox(height: 10),

            // Divider
            Divider(height: 1, color: isDark ? const Color(0xFF1F293D) : const Color(0xFFF1F5F9)),
            const SizedBox(height: 10),

            // Bottom row: Due Date & Priority
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Due date / Resolution date (No dummy dates; accurate calendar-day overdue status)
                Builder(
                  builder: (context) {
                    final statusUpper = item.status.trim().toUpperCase();
                    final isDone = statusUpper == 'COMPLETED' ||
                        statusUpper == 'RESOLVED' ||
                        statusUpper == 'DONE' ||
                        statusUpper == 'CLOSED';
                    final hasDueDate = (item.dueDate != null &&
                            item.dueDate!.trim().isNotEmpty) ||
                        (item.dueDateFmt != null &&
                            item.dueDateFmt!.trim().isNotEmpty);
                    bool effectiveOverdue = false;
                    if (!isDone && hasDueDate) {
                      final parsedDue = item.dueDate != null &&
                              item.dueDate!.trim().isNotEmpty
                          ? DateFormatter.parse(item.dueDate,
                              preserveMidnightDate: true)
                          : null;
                      if (parsedDue != null) {
                        final nowWall = DateFormatter.wallNowInConfig();
                        final todayCal = DateTime.utc(
                            nowWall.year, nowWall.month, nowWall.day);
                        final dueCal = DateTime.utc(
                            parsedDue.year, parsedDue.month, parsedDue.day);
                        effectiveOverdue = dueCal.isBefore(todayCal);
                      } else {
                        effectiveOverdue = item.isOverdue;
                      }
                    }
                    final formattedDue =
                        (item.dueDate != null && item.dueDate!.trim().isNotEmpty)
                            ? DateFormatter.formatShortDate(item.dueDate!,
                                fallback: item.dueDateFmt ?? '')
                            : (item.dueDateFmt ?? '');
                    final dateLabel = statusUpper == 'COMPLETED' &&
                            item.completedDateStr != null
                        ? 'Completed: ${item.completedDateStr}'
                        : (statusUpper == 'RESOLVED' &&
                                item.completedDateStr != null
                            ? 'Resolved: ${item.completedDateStr}'
                            : (formattedDue.isNotEmpty
                                ? 'Due: $formattedDue'
                                : 'No due date'));

                    return Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            statusUpper == 'COMPLETED'
                                ? Icons.check_circle_outline
                                : (statusUpper == 'RESOLVED'
                                    ? Icons.task_alt
                                    : Icons.calendar_today_outlined),
                            size: 13,
                            color: statusUpper == 'COMPLETED'
                                ? const Color(0xFF8B5CF6)
                                : (statusUpper == 'RESOLVED'
                                    ? const Color(0xFF10B981)
                                    : (effectiveOverdue
                                        ? const Color(0xFFEF4444)
                                        : const Color(0xFF94A3B8))),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              dateLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: effectiveOverdue
                                    ? const Color(0xFFEF4444)
                                    : (isDark
                                        ? const Color(0xFF94A3B8)
                                        : const Color(0xFF64748B)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(width: 8),

                // Priority & XP Indicator
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (item.xpReward > 0) ...[
                      Tooltip(
                        message: item.xpDisbursed
                            ? 'Disbursed ${item.xpDisbursedTotal > 0 ? item.xpDisbursedTotal : item.xpReward} XP (${item.xpDisbursedPerMember > 0 ? item.xpDisbursedPerMember : item.effectivePerMemberXp()} XP × ${item.xpDisbursedCount > 0 ? item.xpDisbursedCount : (item.assignees.isNotEmpty ? item.assignees.length : 1)})'
                            : (item.assignees.length > 1
                                ? '${item.xpReward} XP pool • ${item.effectivePerMemberXp()} XP each (${item.assignees.length} assignees) on completion'
                                : '${item.xpReward} XP reward on completion'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: item.xpDisbursed
                                ? const Color(0xFF10B981).withValues(alpha: 0.14)
                                : const Color(0xFFF59E0B).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: item.xpDisbursed
                                  ? const Color(0xFF10B981).withValues(alpha: 0.35)
                                  : const Color(0xFFF59E0B).withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                item.xpDisbursed ? Icons.verified_rounded : Icons.bolt_rounded,
                                size: 11,
                                color: item.xpDisbursed
                                    ? const Color(0xFF059669)
                                    : const Color(0xFFD97706),
                              ),
                              const SizedBox(width: 2),
                              Text(
                                item.assignees.length > 1
                                    ? '${item.xpReward} XP (${item.effectivePerMemberXp()}/ea)'
                                    : '${item.xpReward} XP',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: item.xpDisbursed
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      '=',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: priorityColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      item.priority,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: priorityColor,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAssigneeAvatars() {
    if (item.assignees.isEmpty) {
      return const CircleAvatar(
        radius: 12,
        backgroundColor: Color(0xFFE2E8F0),
        child: Icon(Icons.person, size: 14, color: Color(0xFF64748B)),
      );
    }

    final primary = item.assignees.first;
    final extraCount = item.assignees.length - 1;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: const Color(0xFFDBEAFE),
          child: Text(
            primary.fullName.isNotEmpty ? primary.fullName[0].toUpperCase() : 'U',
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ),
        if (extraCount > 0) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
            ),
            child: Text(
              '+$extraCount',
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF475569),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
