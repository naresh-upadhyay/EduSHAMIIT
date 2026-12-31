import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'lms_course_card.dart';
import 'lms_palette.dart';

/// General Learning Discovery Tab matching Screenshot 1 (Featured Banner,
/// Sub-Tabs, Sorting, Grid/List, Pagination, Progress Ring & Learning Levels).
class LmsGeneralTab extends StatefulWidget {
  final Map<String, dynamic> catalog;
  final Map<String, dynamic> contextData;
  final List<Map<String, dynamic>> levels;
  final String activeContentTab;
  final String activeSort;
  final bool isListMode;
  final bool hasActiveFilters;
  final ValueChanged<String> onContentTabChanged;
  final ValueChanged<String> onSortChanged;
  final ValueChanged<bool> onViewModeChanged;
  final void Function(String courseId, {String? topicId}) onOpenCourse;
  final void Function(Map<String, dynamic> item) onBookmarkItem;
  final void Function(Map<String, dynamic> item) onDownloadItem;
  final ValueChanged<String> onSelectDifficultyFilter;
  final VoidCallback onClearFilters;
  final ValueChanged<int> onPageChanged;
  final int pageSize;
  final ValueChanged<int>? onPageSizeChanged;
  final ValueChanged<int> onUpdateDailyGoal;
  final VoidCallback onRefresh;

  const LmsGeneralTab({
    super.key,
    required this.catalog,
    required this.contextData,
    required this.levels,
    required this.activeContentTab,
    required this.activeSort,
    required this.isListMode,
    required this.hasActiveFilters,
    required this.onContentTabChanged,
    required this.onSortChanged,
    required this.onViewModeChanged,
    required this.onOpenCourse,
    required this.onBookmarkItem,
    required this.onDownloadItem,
    required this.onSelectDifficultyFilter,
    required this.onClearFilters,
    required this.onPageChanged,
    this.pageSize = 12,
    this.onPageSizeChanged,
    required this.onUpdateDailyGoal,
    required this.onRefresh,
  });

  @override
  State<LmsGeneralTab> createState() => _LmsGeneralTabState();
}

class _LmsGeneralTabState extends State<LmsGeneralTab> {
  int _featuredIdx = 0;

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final featured = (widget.catalog['featured_courses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final items = (widget.catalog['items'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final counts = Map<String, dynamic>.from(widget.catalog['tab_counts'] as Map? ?? {});
    final page = (widget.catalog['page'] as num?)?.toInt() ?? 1;
    final totalCount = (widget.catalog['total_count'] as num?)?.toInt() ?? items.length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final showSidePanel = constraints.maxWidth >= 1040;
        final mainContent = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (featured.isNotEmpty) _buildHeroBanner(p, featured),
            const SizedBox(height: 16),
            _buildToolbar(p, counts),
            const SizedBox(height: 14),
            if (items.isEmpty)
              _buildEmptyState(p)
            else
              _buildGridOrList(constraints.maxWidth - (showSidePanel ? 336 : 0), items),
            const SizedBox(height: 16),
            if (totalCount > 0)
              AppPaginationBar(
                currentPage: page,
                totalItems: totalCount,
                pageSize: widget.pageSize,
                currentItemCount: items.length,
                pageSizes: const [6, 12, 24, 48],
                itemLabel: 'items',
                onPageChanged: widget.onPageChanged,
                onPageSizeChanged: widget.onPageSizeChanged,
              ),
          ],
        );

        if (!showSidePanel) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              mainContent,
              const SizedBox(height: 20),
              _buildRightPanel(p),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: mainContent),
            const SizedBox(width: 18),
            SizedBox(width: 316, child: _buildRightPanel(p)),
          ],
        );
      },
    );
  }

  Widget _buildHeroBanner(LmsPalette p, List<Map<String, dynamic>> featured) {
    final safeIdx = _featuredIdx.clamp(0, featured.length - 1);
    final fc = featured[safeIdx];
    final lessons = (fc['lesson_count'] as num?)?.toInt() ?? 6;
    final mins = (fc['estimated_duration_minutes'] as num?)?.toInt() ?? 120;
    final diff = fc['difficulty_level']?.toString() ?? 'Basic';
    final thumbUrl = LmsPalette.resolveUrl(fc['thumbnail_url']?.toString());

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: p.heroBannerGradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: p.primaryDeep.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Featured Learning Path',
                    style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  fc['title']?.toString() ?? 'Featured Path',
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, height: 1.15),
                ),
                const SizedBox(height: 6),
                Text(
                  fc['description']?.toString() ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 13.5, height: 1.35),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _HeroMetric(Icons.menu_book_rounded, '$lessons Lessons'),
                    _HeroMetric(Icons.schedule_rounded, LmsPalette.formatMinutes(mins)),
                    _HeroMetric(Icons.bar_chart_rounded, '${diff.isEmpty ? 'Basic' : '${diff[0].toUpperCase()}${diff.substring(1)}'} to Advance'),
                    ElevatedButton.icon(
                      onPressed: () => widget.onOpenCourse(fc['id'].toString()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: p.primaryDeep,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                      label: const Text('Start Learning', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (featured.length > 1) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: List.generate(featured.length, (i) {
                      final active = i == safeIdx;
                      return GestureDetector(
                        onTap: () => setState(() => _featuredIdx = i),
                        child: Container(
                          width: active ? 20 : 7,
                          height: 7,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: BoxDecoration(
                            color: active ? Colors.white : Colors.white.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ],
            ),
          ),
          if (MediaQuery.of(context).size.width >= 700 && thumbUrl.isNotEmpty) ...[
            const SizedBox(width: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 190,
                height: 132,
                child: Image.network(
                  thumbUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildToolbar(LmsPalette p, Map<String, dynamic> counts) {
    final tabs = [
      ('all', 'All Courses (${counts['all'] ?? 0})'),
      ('in_progress', 'In Progress (${counts['in_progress'] ?? 0})'),
      ('completed', 'Completed (${counts['completed'] ?? 0})'),
      ('bookmarked', 'Bookmarked (${counts['bookmarked'] ?? 0})'),
      ('lessons', 'Lessons (${counts['lessons'] ?? 0})'),
      ('practice', 'Practice (${counts['practice'] ?? 0})'),
      ('learning_materials', 'Materials (${counts['learning_materials'] ?? 0})'),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: tabs.map((t) {
              final active = widget.activeContentTab == t.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  selected: active,
                  label: Text(t.$2),
                  onSelected: (_) => widget.onContentTabChanged(t.$1),
                  selectedColor: p.primary,
                  backgroundColor: p.surfaceAlt,
                  side: BorderSide(color: active ? p.primary : p.border),
                  labelStyle: TextStyle(
                    color: active ? Colors.white : p.text,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                  showCheckmark: false,
                ),
              );
            }).toList(),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.hasActiveFilters) ...[
              TextButton.icon(
                onPressed: widget.onClearFilters,
                icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                label: const Text('Clear Filters'),
              ),
              const SizedBox(width: 2),
            ],
            SizedBox(
              width: 205,
              child: AppSearchableDropdown<String>(
                value: widget.activeSort,
                items: const ['recently_added', 'most_popular', 'highest_rated', 'highest_xp', 'most_completed', 'recommended'],
                itemLabel: (v) {
                  switch (v) {
                    case 'most_popular': return 'Sort: Most Popular';
                    case 'highest_rated': return 'Sort: Highest Rated';
                    case 'highest_xp': return 'Sort: Highest XP';
                    case 'most_completed': return 'Sort: Most Completed';
                    case 'recommended': return 'Sort: Recommended';
                    default: return 'Sort: Recently Added';
                  }
                },
                compact: true,
                isDense: true,
                onChanged: (v) {
                  if (v != null) widget.onSortChanged(v);
                },
              ),
            ),
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Grid View',
                    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      backgroundColor: !widget.isListMode ? p.surface : Colors.transparent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () => widget.onViewModeChanged(false),
                    icon: Icon(
                      Icons.grid_view_rounded,
                      size: 18,
                      color: !widget.isListMode ? p.primary : p.textMuted,
                    ),
                  ),
                  IconButton(
                    tooltip: 'List View',
                    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      backgroundColor: widget.isListMode ? p.surface : Colors.transparent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () => widget.onViewModeChanged(true),
                    icon: Icon(
                      Icons.view_list_rounded,
                      size: 18,
                      color: widget.isListMode ? p.primary : p.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
    );
  }

  Widget _buildGridOrList(double availWidth, List<Map<String, dynamic>> items) {
    if (widget.isListMode) {
      return Column(
        children: items
            .map(
              (item) => LmsCourseCard(
                item: item,
                isListMode: true,
                onOpen: () => widget.onOpenCourse(
                  (item['course_id'] ?? item['id']).toString(),
                  topicId: item['topic_id']?.toString(),
                ),
                onBookmark: () => widget.onBookmarkItem(item),
                onDownload: item['item_kind'] == 'resource' ? () => widget.onDownloadItem(item) : null,
              ),
            )
            .toList(),
      );
    }

    final cols = availWidth >= 880 ? 3 : (availWidth >= 560 ? 2 : 1);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
        mainAxisExtent: cols == 1 ? 392 : (cols == 2 ? 378 : 372),
      ),
      itemBuilder: (context, idx) {
        final item = items[idx];
        return LmsCourseCard(
          item: item,
          onOpen: () => widget.onOpenCourse(
            (item['course_id'] ?? item['id']).toString(),
            topicId: item['topic_id']?.toString(),
          ),
          onBookmark: () => widget.onBookmarkItem(item),
          onDownload: item['item_kind'] == 'resource' ? () => widget.onDownloadItem(item) : null,
        );
      },
    );
  }

  Widget _buildRightPanel(LmsPalette p) {
    final prog = Map<String, dynamic>.from(widget.contextData['learning_progress'] as Map? ?? {});
    final overallPct = (prog['overall_pct'] as num?)?.toInt() ?? 0;
    final inProgress = (prog['in_progress_count'] as num?)?.toInt() ?? 0;
    final totalAvail = (prog['total_available'] as num?)?.toInt() ?? 0;
    final goalTarget = (prog['daily_goal_target'] as num?)?.toInt() ?? 1;
    final goalDone = (prog['daily_goal_done'] as num?)?.toInt() ?? 0;

    return Column(
      children: [
        // My Learning Progress Card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.star_rounded, color: p.primary, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'My Learning Progress',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  SizedBox(
                    width: 68,
                    height: 68,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CircularProgressIndicator(
                          value: overallPct / 100.0,
                          strokeWidth: 7,
                          backgroundColor: p.border,
                          valueColor: AlwaysStoppedAnimation(p.primary),
                        ),
                        Text(
                          '$overallPct%',
                          style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: InkWell(
                      onTap: () => widget.onContentTabChanged('in_progress'),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$inProgress of $totalAvail courses in progress',
                              style: TextStyle(color: p.text, fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: p.textMuted),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              InkWell(
                onTap: () => _showSetDailyGoalDialog(p, goalTarget),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.track_changes_rounded, color: p.purple, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Today's Goal", style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                            Text('Complete $goalTarget lesson${goalTarget == 1 ? '' : 's'}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                          ],
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _showSetDailyGoalDialog(p, goalTarget),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side: BorderSide(color: p.primary.withValues(alpha: 0.4)),
                        ),
                        icon: Icon(Icons.edit_rounded, size: 14, color: p.primary),
                        label: Text('$goalDone/$goalTarget', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: (goalDone / goalTarget).clamp(0.0, 1.0),
                  minHeight: 7,
                  backgroundColor: p.border,
                  valueColor: AlwaysStoppedAnimation(goalDone >= goalTarget ? p.success : p.primary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Learning Levels Card matching Screenshot 1
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.signal_cellular_alt_rounded, color: p.primary, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Learning Levels', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 15)),
                        Text('(for Subject Filter)', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...widget.levels.map((lvl) {
                final code = lvl['code']?.toString() ?? 'basic';
                final label = lvl['label']?.toString() ?? 'Basic';
                final desc = lvl['description']?.toString() ?? '';
                final fg = p.levelFg(code);
                final bg = p.levelBg(code);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => widget.onSelectDifficultyFilter(code),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: bg.withValues(alpha: p.isDark ? 0.55 : 0.7),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: fg.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(color: fg, borderRadius: BorderRadius.circular(9)),
                            child: const Icon(Icons.school_rounded, color: Colors.white, size: 18),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(label, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                                if (desc.isNotEmpty)
                                  Text(desc, style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                              ],
                            ),
                          ),
                          Icon(Icons.arrow_forward_ios_rounded, size: 13, color: fg),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showSetDailyGoalDialog(LmsPalette p, int currentGoal) async {
    int draftGoal = currentGoal.clamp(1, 20);
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          backgroundColor: p.surface,
          title: Text("Set Today's Learning Goal", style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Choose how many lessons you aim to complete today:', style: TextStyle(color: p.textMuted, fontSize: 13)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [1, 2, 3, 5, 8, 10].map((val) {
                  final active = draftGoal == val;
                  return ChoiceChip(
                    label: Text('$val lesson${val == 1 ? '' : 's'}'),
                    selected: active,
                    selectedColor: p.primary,
                    labelStyle: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700),
                    showCheckmark: false,
                    onSelected: (_) => setSt(() => draftGoal = val),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.outlined(
                    onPressed: draftGoal > 1 ? () => setSt(() => draftGoal--) : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Text('$draftGoal / day', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
                  ),
                  IconButton.outlined(
                    onPressed: draftGoal < 20 ? () => setSt(() => draftGoal++) : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onUpdateDailyGoal(draftGoal);
              },
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Save Goal'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(LmsPalette p) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(36),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        children: [
          Icon(Icons.search_off_rounded, size: 48, color: p.textMuted),
          const SizedBox(height: 10),
          Text('No courses match your filters', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          Text('Try clearing active filters or exploring another subject.', style: TextStyle(color: p.textMuted, fontSize: 13)),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            children: [
              ElevatedButton(onPressed: widget.onClearFilters, child: const Text('Clear Filters')),
              OutlinedButton(onPressed: widget.onRefresh, child: const Text('Refresh')),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  final IconData icon;
  final String text;
  const _HeroMetric(this.icon, this.text);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Colors.white70, size: 15),
        const SizedBox(width: 5),
        Text(text, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
