import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'lms_course_card.dart';
import 'lms_palette.dart';

/// Subject-wise Learning Discovery Tab matching Screenshot 5:
/// Left Subject selector, Subject Hub banner, Basic/Medium/Hard/Advance
/// level selector, content tabs, recommendations & responsive Grid/List.
class LmsSubjectTab extends StatefulWidget {
  final Map<String, dynamic> catalog;
  final List<Map<String, dynamic>> levels;
  final String? selectedSubjectId;
  final String? selectedDifficulty;
  final String activeContentTab;
  final String activeSort;
  final bool isListMode;
  final ValueChanged<String?> onSubjectChanged;
  final ValueChanged<String?> onDifficultyChanged;
  final ValueChanged<String> onContentTabChanged;
  final ValueChanged<String> onSortChanged;
  final ValueChanged<bool> onViewModeChanged;
  final void Function(String courseId, {String? topicId}) onOpenCourse;
  final void Function(Map<String, dynamic> item) onBookmarkItem;
  final VoidCallback onClearFilters;
  final int pageSize;
  final ValueChanged<int>? onPageChanged;
  final ValueChanged<int>? onPageSizeChanged;

  const LmsSubjectTab({
    super.key,
    required this.catalog,
    required this.levels,
    required this.selectedSubjectId,
    required this.selectedDifficulty,
    required this.activeContentTab,
    required this.activeSort,
    required this.isListMode,
    required this.onSubjectChanged,
    required this.onDifficultyChanged,
    required this.onContentTabChanged,
    required this.onSortChanged,
    required this.onViewModeChanged,
    required this.onOpenCourse,
    required this.onBookmarkItem,
    required this.onClearFilters,
    this.pageSize = 12,
    this.onPageChanged,
    this.onPageSizeChanged,
  });

  @override
  State<LmsSubjectTab> createState() => _LmsSubjectTabState();
}

class _LmsSubjectTabState extends State<LmsSubjectTab> {
  final TextEditingController _subSearchCtrl = TextEditingController();
  String _subQuery = '';

  @override
  void dispose() {
    _subSearchCtrl.dispose();
    super.dispose();
  }

  IconData _subjectIcon(String name) {
    final l = name.toLowerCase();
    if (l.contains('math')) return Icons.functions_rounded;
    if (l.contains('sci') || l.contains('bio') || l.contains('chem')) return Icons.science_rounded;
    if (l.contains('phys')) return Icons.bolt_rounded;
    if (l.contains('comp') || l.contains('prog')) return Icons.computer_rounded;
    if (l.contains('geo') || l.contains('soc')) return Icons.public_rounded;
    if (l.contains('eng') || l.contains('hind')) return Icons.menu_book_rounded;
    return Icons.auto_stories_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final subjects = (widget.catalog['subjects'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((s) => _subQuery.isEmpty || (s['name']?.toString() ?? '').toLowerCase().contains(_subQuery))
        .toList();
    final items = (widget.catalog['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final counts = Map<String, dynamic>.from(widget.catalog['tab_counts'] as Map? ?? {});
    final page = (widget.catalog['page'] as num?)?.toInt() ?? 1;
    final totalCount = (widget.catalog['total_count'] as num?)?.toInt() ?? items.length;
    final banner = widget.catalog['subject_banner'] is Map
        ? Map<String, dynamic>.from(widget.catalog['subject_banner'] as Map)
        : null;
    final recommended = (widget.catalog['recommended_courses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final subjectPanel = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Select Subject', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 10),
          TextField(
            controller: _subSearchCtrl,
            onChanged: (v) => setState(() => _subQuery = v.trim().toLowerCase()),
            style: TextStyle(color: p.text, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search subject...',
              hintStyle: TextStyle(color: p.textMuted, fontSize: 13),
              prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.textMuted),
              isDense: true,
              filled: true,
              fillColor: p.surfaceAlt,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
            ),
          ),
          const SizedBox(height: 10),
          Material(
            color: Colors.transparent,
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  selected: widget.selectedSubjectId == null,
                  selectedTileColor: p.primary.withValues(alpha: 0.12),
                  leading: Icon(Icons.apps_rounded, size: 18, color: widget.selectedSubjectId == null ? p.primary : p.textMuted),
                  title: Text(
                    'All Subjects',
                    style: TextStyle(
                      color: widget.selectedSubjectId == null ? p.primary : p.text,
                      fontWeight: widget.selectedSubjectId == null ? FontWeight.w700 : FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  onTap: () => widget.onSubjectChanged(null),
                ),
                const SizedBox(height: 4),
                ...subjects.map((s) {
                  final sid = s['id']?.toString();
                  final name = s['name']?.toString() ?? 'Subject';
                  final cnt = (s['count'] as num?)?.toInt() ?? 0;
                  final active = sid == widget.selectedSubjectId;
                  return ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    selected: active,
                    selectedTileColor: p.primary.withValues(alpha: 0.12),
                    leading: Icon(_subjectIcon(name), size: 18, color: active ? p.primary : p.textMuted),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? p.primary : p.text,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    trailing: Text(
                      '($cnt)',
                      style: TextStyle(color: active ? p.primary : p.textMuted, fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                    onTap: () => widget.onSubjectChanged(sid),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );

    final mainRight = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Subject Banner
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: p.heroBannerGradient,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        banner != null
                            ? 'Subject: ${banner['name']}  |  ${banner['class_label']}'
                            : 'Subject Discovery Hub',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      banner != null ? '${banner['name']} Learning Hub' : 'All Subjects Learning Hub',
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      banner?['description']?.toString() ??
                          'Explore concepts, watch lessons, practice and master topics from basic to advance levels.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (banner != null) ...[
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${banner['course_count'] ?? 0} Courses', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                      Text('${banner['material_count'] ?? 0} Resources', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Difficulty Level Selector matching Screenshot 5
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Choose Learning Level:', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
              ChoiceChip(
                label: const Text('All Levels'),
                selected: widget.selectedDifficulty == null || widget.selectedDifficulty!.isEmpty,
                onSelected: (_) => widget.onDifficultyChanged(null),
                selectedColor: p.primary,
                labelStyle: TextStyle(
                  color: (widget.selectedDifficulty == null || widget.selectedDifficulty!.isEmpty) ? Colors.white : p.text,
                  fontWeight: FontWeight.w600,
                ),
                showCheckmark: false,
              ),
              ...widget.levels.map((lvl) {
                final code = lvl['code']?.toString() ?? 'basic';
                final label = lvl['label']?.toString() ?? code;
                final active = widget.selectedDifficulty?.toLowerCase() == code.toLowerCase();
                return ChoiceChip(
                  label: Text(label),
                  selected: active,
                  onSelected: (_) => widget.onDifficultyChanged(active ? null : code),
                  selectedColor: p.levelBg(code),
                  backgroundColor: p.levelBg(code).withValues(alpha: 0.4),
                  side: BorderSide(color: active ? p.levelFg(code) : p.levelFg(code).withValues(alpha: 0.25), width: active ? 1.6 : 1),
                  labelStyle: TextStyle(color: p.levelFg(code), fontWeight: FontWeight.w700),
                  avatar: active ? Icon(Icons.check_circle_rounded, size: 16, color: p.levelFg(code)) : null,
                  showCheckmark: false,
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Sub-tabs + Sort + View mode
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ('all', 'All (${counts['all'] ?? 0})'),
                ('courses', 'Courses (${counts['courses'] ?? 0})'),
                ('lessons', 'Lessons (${counts['lessons'] ?? 0})'),
                ('practice', 'Practice (${counts['practice'] ?? 0})'),
              ].map((t) {
                final active = widget.activeContentTab == t.$1;
                return ChoiceChip(
                  label: Text(t.$2),
                  selected: active,
                  onSelected: (_) => widget.onContentTabChanged(t.$1),
                  selectedColor: p.primary,
                  backgroundColor: p.surface,
                  side: BorderSide(color: active ? p.primary : p.border),
                  labelStyle: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w600, fontSize: 12.5),
                  showCheckmark: false,
                );
              }).toList(),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 215,
                  child: AppSearchableDropdown<String>(
                    value: widget.activeSort,
                    items: const ['recently_added', 'highest_xp', 'highest_rated', 'recommended'],
                    itemLabel: (v) {
                      switch (v) {
                        case 'highest_xp': return 'Sort: Highest XP';
                        case 'highest_rated': return 'Sort: Highest Rated';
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
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => widget.onViewModeChanged(!widget.isListMode),
                  icon: Icon(widget.isListMode ? Icons.grid_view_rounded : Icons.view_list_rounded, color: p.primary),
                  tooltip: widget.isListMode ? 'Switch to Grid' : 'Switch to List',
                ),
              ],
            ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            if (items.isEmpty) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
                child: Column(
                  children: [
                    Icon(Icons.menu_book_outlined, size: 42, color: p.textMuted),
                    const SizedBox(height: 8),
                    Text('No matching courses for this level yet', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    OutlinedButton(onPressed: widget.onClearFilters, child: const Text('Show All Levels & Subjects')),
                  ],
                ),
              );
            }
            if (widget.isListMode) {
              return Column(
                children: items
                    .map((item) => LmsCourseCard(
                          item: item,
                          isListMode: true,
                          onOpen: () => widget.onOpenCourse(
                            (item['course_id'] ?? item['id']).toString(),
                            topicId: item['topic_id']?.toString(),
                          ),
                          onBookmark: () => widget.onBookmarkItem(item),
                        ))
                    .toList(),
              );
            }
            final cols = c.maxWidth >= 860 ? 3 : (c.maxWidth >= 520 ? 2 : 1);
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
                );
              },
            );
          },
        ),
        if (totalCount > 0 && widget.onPageChanged != null) ...[
          const SizedBox(height: 16),
          AppPaginationBar(
            currentPage: page,
            totalItems: totalCount,
            pageSize: widget.pageSize,
            currentItemCount: items.length,
            pageSizes: const [6, 12, 24, 48],
            itemLabel: 'items',
            onPageChanged: widget.onPageChanged!,
            onPageSizeChanged: widget.onPageSizeChanged,
          ),
        ],
        if (recommended.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text('Recommended for You', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 10),
          SizedBox(
            height: 106,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: recommended.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, idx) {
                final rec = recommended[idx];
                return SizedBox(
                  width: 280,
                  child: Card(
                    elevation: 0,
                    color: p.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                    child: InkWell(
                      onTap: () => widget.onOpenCourse(rec['id'].toString()),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 72,
                                height: 72,
                                child: Image.network(
                                  LmsPalette.resolveUrl(rec['thumbnail_url']?.toString()),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(color: p.primary.withValues(alpha: 0.15), child: Icon(Icons.school_rounded, color: p.primary)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(rec['title']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                  const SizedBox(height: 4),
                                  Text('${rec['subject_name']} • +${rec['xp_reward']} XP', style: TextStyle(color: p.primary, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 860) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              subjectPanel,
              const SizedBox(height: 16),
              mainRight,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 248, child: subjectPanel),
            const SizedBox(width: 18),
            Expanded(child: mainRight),
          ],
        );
      },
    );
  }
}
