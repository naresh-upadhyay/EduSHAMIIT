import 'package:flutter/material.dart';
import 'lms_palette.dart';

/// Shared Enterprise LMS Card supporting Grid View, List View, Courses,
/// Assignments (Mandatory/Due Date), Lessons, Practice & Downloadable Resources.
class LmsCourseCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final bool isListMode;
  final VoidCallback onOpen;
  final VoidCallback onBookmark;
  final VoidCallback? onDownload;

  const LmsCourseCard({
    super.key,
    required this.item,
    this.isListMode = false,
    required this.onOpen,
    required this.onBookmark,
    this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final title = item['title']?.toString() ?? 'Untitled Course';
    final desc = item['description']?.toString() ?? '';
    final subject = item['subject_name']?.toString() ?? 'General';
    final difficulty = item['difficulty_level']?.toString() ?? 'basic';
    final diffLabel = difficulty.isEmpty ? 'Basic' : '${difficulty[0].toUpperCase()}${difficulty.substring(1).toLowerCase()}';
    final lessons = (item['lesson_count'] as num?)?.toInt() ?? 1;
    final mins = (item['estimated_duration_minutes'] as num?)?.toInt() ?? 30;
    final xp = (item['xp_reward'] as num?)?.toInt() ?? 100;
    final pct = ((item['completion_pct'] as num?)?.toDouble() ?? 0).clamp(0.0, 100.0);
    final isBookmarked = item['is_bookmarked'] == true;
    final isMandatory = item['is_mandatory'] == true;
    final itemKind = item['item_kind']?.toString() ?? 'course';
    final contentType = item['content_type']?.toString() ?? 'Course';
    final teacherName = item['teacher_name']?.toString();
    final dueDate = item['due_date']?.toString();
    final thumbUrl = LmsPalette.resolveUrl(item['thumbnail_url']?.toString());
    final isCompleted = pct >= 100;

    final thumbWidget = Stack(
      fit: StackFit.expand,
      children: [
        if (thumbUrl.isNotEmpty)
          Image.network(
            thumbUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _FallbackThumb(subject: subject, palette: p),
          )
        else
          _FallbackThumb(subject: subject, palette: p),
        // Bottom gradient for duration badge
        Positioned(
          left: 8,
          bottom: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 13),
                const SizedBox(width: 2),
                Text(
                  LmsPalette.formatMinutes(mins),
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
        if (isMandatory)
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: p.danger,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                'Mandatory',
                style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        Positioned(
          right: 8,
          top: 8,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: p.xpBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: p.xpGold.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star_rounded, color: p.xpGold, size: 13),
                    const SizedBox(width: 2),
                    Text(
                      '+$xp XP',
                      style: TextStyle(
                        color: p.isDark ? p.xpGold : const Color(0xFFB45309),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: onBookmark,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isBookmarked ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded,
                    color: isBookmarked ? p.xpGold : Colors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final actionButton = itemKind == 'resource' && onDownload != null
        ? IconButton(
            tooltip: 'Download Resource',
            onPressed: onDownload,
            style: IconButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(34, 34),
            ),
            icon: const Icon(Icons.download_rounded, size: 17),
          )
        : Tooltip(
            message: isCompleted ? 'Completed (Review)' : (pct > 0 ? 'Continue Learning' : 'Start Learning'),
            child: InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: isCompleted ? p.success : p.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isCompleted ? Icons.check_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
            ),
          );

    final metaBadges = Wrap(
      spacing: 5,
      runSpacing: 3,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: p.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            subject,
            style: TextStyle(color: p.primary, fontSize: 10.5, fontWeight: FontWeight.w600),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: p.levelBg(difficulty),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            diffLabel,
            style: TextStyle(color: p.levelFg(difficulty), fontSize: 10.5, fontWeight: FontWeight.w700),
          ),
        ),
        if (itemKind != 'course')
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: p.border),
            ),
            child: Text(
              contentType,
              style: TextStyle(color: p.textMuted, fontSize: 10.5, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );

    if (isListMode) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isDark ? 0.16 : 0.03),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onOpen,
            borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(
              builder: (context, cardBox) {
                final isNarrowCard = cardBox.maxWidth < 520;
                return Row(
                  crossAxisAlignment: isNarrowCard
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: isNarrowCard ? 104 : 148,
                        height: isNarrowCard ? 84 : 92,
                        child: thumbWidget,
                      ),
                    ),
                    SizedBox(width: isNarrowCard ? 10 : 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: isNarrowCard ? 14 : 15),
                          ),
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              desc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.textMuted, fontSize: 12),
                            ),
                          ],
                          const SizedBox(height: 6),
                          metaBadges,
                          const SizedBox(height: 6),
                          if (isNarrowCard) ...[
                            Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.menu_book_outlined, size: 13, color: p.textMuted),
                                    const SizedBox(width: 4),
                                    Text('$lessons Lesson${lessons == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.schedule_rounded, size: 13, color: p.textMuted),
                                    const SizedBox(width: 4),
                                    Text(LmsPalette.formatMinutes(mins), style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                                  ],
                                ),
                                if (dueDate != null && dueDate.isNotEmpty)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.event_rounded, size: 13, color: p.warning),
                                      const SizedBox(width: 4),
                                      Text('Due ${dueDate.split('T').first}', style: TextStyle(fontSize: 11.5, color: p.warning, fontWeight: FontWeight.w600)),
                                    ],
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: pct / 100.0,
                                      minHeight: 6,
                                      backgroundColor: p.border,
                                      valueColor: AlwaysStoppedAnimation(isCompleted ? p.success : p.primary),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text('${pct.round()}%', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.text)),
                                const SizedBox(width: 8),
                                actionButton,
                              ],
                            ),
                          ] else
                            Row(
                              children: [
                                Icon(Icons.menu_book_outlined, size: 13, color: p.textMuted),
                                const SizedBox(width: 4),
                                Text('$lessons Lesson${lessons == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                                const SizedBox(width: 10),
                                Icon(Icons.schedule_rounded, size: 13, color: p.textMuted),
                                const SizedBox(width: 4),
                                Text(LmsPalette.formatMinutes(mins), style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                                if (dueDate != null && dueDate.isNotEmpty) ...[
                                  const SizedBox(width: 10),
                                  Icon(Icons.event_rounded, size: 13, color: p.warning),
                                  const SizedBox(width: 4),
                                  Text('Due ${dueDate.split('T').first}', style: TextStyle(fontSize: 11.5, color: p.warning, fontWeight: FontWeight.w600)),
                                ],
                                const Spacer(),
                                SizedBox(
                                  width: 110,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: pct / 100.0,
                                      minHeight: 6,
                                      backgroundColor: p.border,
                                      valueColor: AlwaysStoppedAnimation(isCompleted ? p.success : p.primary),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text('${pct.round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.text)),
                                const SizedBox(width: 10),
                                actionButton,
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isDark ? 0.18 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                child: AspectRatio(aspectRatio: 16 / 8.5, child: thumbWidget),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.8, height: 1.25),
                          ),
                          const SizedBox(height: 6),
                          metaBadges,
                          if (teacherName != null && teacherName.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              'By $teacherName${dueDate != null && dueDate.isNotEmpty ? ' • Due ${dueDate.split('T').first}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: p.textMuted, fontWeight: FontWeight.w500),
                            ),
                          ],
                        ],
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.menu_book_outlined, size: 13, color: p.textMuted),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  '$lessons Lesson${lessons == 1 ? '' : 's'}  •  ${LmsPalette.formatMinutes(mins)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: p.textMuted, fontWeight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: pct / 100.0,
                                    minHeight: 6,
                                    backgroundColor: p.border,
                                    valueColor: AlwaysStoppedAnimation(isCompleted ? p.success : p.primary),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${pct.round()}%',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: isCompleted ? p.success : p.textMuted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              actionButton,
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FallbackThumb extends StatelessWidget {
  final String subject;
  final LmsPalette palette;
  const _FallbackThumb({required this.subject, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: palette.heroBannerGradient),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.auto_stories_rounded, color: Colors.white70, size: 32),
          const SizedBox(height: 4),
          Text(subject, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }
}
