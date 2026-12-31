import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'lms_course_card.dart';
import 'lms_palette.dart';

/// Class-Section Learning Space Tab matching Screenshot 6:
/// Left Class/Section Selector (role-locked for students) + 5 Navigation Sections
/// (My Class Content, Assigned by Teacher, Class Resources, Study Material, Practice & Revision).
class LmsClassSectionTab extends StatelessWidget {
  final Map<String, dynamic> catalog;
  final Map<String, dynamic> contextData;
  final List<Map<String, dynamic>> classes;
  final List<Map<String, dynamic>> sections;
  final bool canSwitchClassSection;
  final String? selectedClassId;
  final String? selectedSectionId;
  final String? selectedSubjectId;
  final String activeClassNav;
  final String activeContentTab;
  final String activeSort;
  final bool isListMode;
  final void Function(String? classId, String? sectionId) onApplyClassSection;
  final ValueChanged<String> onClassNavChanged;
  final ValueChanged<String?> onSubjectChanged;
  final ValueChanged<String> onContentTabChanged;
  final ValueChanged<String> onSortChanged;
  final ValueChanged<bool> onViewModeChanged;
  final void Function(String courseId, {String? topicId}) onOpenCourse;
  final void Function(Map<String, dynamic> item) onBookmarkItem;
  final void Function(Map<String, dynamic> item) onDownloadItem;
  final int pageSize;
  final ValueChanged<int>? onPageChanged;
  final ValueChanged<int>? onPageSizeChanged;

  const LmsClassSectionTab({
    super.key,
    required this.catalog,
    required this.contextData,
    required this.classes,
    required this.sections,
    required this.canSwitchClassSection,
    required this.selectedClassId,
    required this.selectedSectionId,
    required this.selectedSubjectId,
    required this.activeClassNav,
    required this.activeContentTab,
    required this.activeSort,
    required this.isListMode,
    required this.onApplyClassSection,
    required this.onClassNavChanged,
    required this.onSubjectChanged,
    required this.onContentTabChanged,
    required this.onSortChanged,
    required this.onViewModeChanged,
    required this.onOpenCourse,
    required this.onBookmarkItem,
    required this.onDownloadItem,
    this.pageSize = 12,
    this.onPageChanged,
    this.onPageSizeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final classBanner = Map<String, dynamic>.from(catalog['class_banner'] as Map? ?? {});
    final subjects = (catalog['subjects'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final items = (catalog['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final counts = Map<String, dynamic>.from(catalog['tab_counts'] as Map? ?? {});
    final page = (catalog['page'] as num?)?.toInt() ?? 1;
    final totalCount = (catalog['total_count'] as num?)?.toInt() ?? items.length;
    final assignedCount = (catalog['assigned_count'] as num?)?.toInt() ?? 0;

    final classLabel = classBanner['class_name']?.toString() ?? contextData['class_name']?.toString() ?? 'Grade VIII';
    final sectionLabel = classBanner['section_name']?.toString() ?? contextData['section_name']?.toString() ?? 'A';
    final sessionLabel = classBanner['academic_session']?.toString() ?? contextData['academic_session']?.toString() ?? '2026-27';

    final filteredSections = selectedClassId == null
        ? sections
        : sections.where((s) => s['class_id']?.toString() == selectedClassId).toList();

    final leftNav = _ClassLeftSidebar(
      palette: p,
      classes: classes,
      sections: filteredSections,
      canSwitch: canSwitchClassSection,
      initialClassId: selectedClassId ?? contextData['class_id']?.toString(),
      initialSectionId: selectedSectionId ?? contextData['section_id']?.toString(),
      activeNav: activeClassNav,
      assignedCount: assignedCount,
      onApply: onApplyClassSection,
      onNavSelected: onClassNavChanged,
    );

    final rightArea = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // My Class Learning Space Banner matching Screenshot 6
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(gradient: p.heroBannerGradient, borderRadius: BorderRadius.circular(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
                      child: Text(
                        '$classLabel - $sectionLabel  •  Session $sessionLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('My Class Learning Space', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                'Learning materials, courses, teacher assignments and practice resources curated for your class and section.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 13),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Subject filter pills
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('All Subjects (${counts['all'] ?? items.length})'),
                  selected: selectedSubjectId == null,
                  onSelected: (_) => onSubjectChanged(null),
                  selectedColor: p.primary,
                  backgroundColor: p.surface,
                  side: BorderSide(color: selectedSubjectId == null ? p.primary : p.border),
                  labelStyle: TextStyle(color: selectedSubjectId == null ? Colors.white : p.text, fontWeight: FontWeight.w600, fontSize: 12.5),
                  showCheckmark: false,
                ),
              ),
              ...subjects.map((s) {
                final sid = s['id']?.toString();
                final active = sid == selectedSubjectId;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('${s['name']} (${s['count'] ?? 0})'),
                    selected: active,
                    onSelected: (_) => onSubjectChanged(active ? null : sid),
                    selectedColor: p.primary,
                    backgroundColor: p.surface,
                    side: BorderSide(color: active ? p.primary : p.border),
                    labelStyle: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w600, fontSize: 12.5),
                    showCheckmark: false,
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Sub-tabs + Sort + Grid/List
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
                  ('notes', 'Notes'),
                  ('practice', 'Practice (${counts['practice'] ?? 0})'),
                ].map((t) {
                  final active = activeContentTab == t.$1;
                  return ChoiceChip(
                    label: Text(t.$2),
                    selected: active,
                    onSelected: (_) => onContentTabChanged(t.$1),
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
                      value: activeSort,
                      items: const ['recently_added', 'highest_xp', 'most_completed'],
                      itemLabel: (v) {
                        switch (v) {
                          case 'highest_xp': return 'Sort: Highest XP';
                          case 'most_completed': return 'Sort: Most Completed';
                          default: return 'Sort: Recently Added';
                        }
                      },
                      compact: true,
                      isDense: true,
                      onChanged: (v) {
                        if (v != null) onSortChanged(v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: () => onViewModeChanged(!isListMode),
                    icon: Icon(isListMode ? Icons.grid_view_rounded : Icons.view_list_rounded, color: p.primary),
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
                    Icon(Icons.class_outlined, size: 42, color: p.textMuted),
                    const SizedBox(height: 8),
                    Text('No items in this section yet', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('Check My Class Content or switch subject filters.', style: TextStyle(color: p.textMuted, fontSize: 13)),
                  ],
                ),
              );
            }
            if (isListMode) {
              return Column(
                children: items
                    .map((item) => LmsCourseCard(
                          item: item,
                          isListMode: true,
                          onOpen: () => onOpenCourse(
                            (item['course_id'] ?? item['id']).toString(),
                            topicId: item['topic_id']?.toString(),
                          ),
                          onBookmark: () => onBookmarkItem(item),
                          onDownload: item['item_kind'] == 'resource' ? () => onDownloadItem(item) : null,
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
                  onOpen: () => onOpenCourse(
                    (item['course_id'] ?? item['id']).toString(),
                    topicId: item['topic_id']?.toString(),
                  ),
                  onBookmark: () => onBookmarkItem(item),
                  onDownload: item['item_kind'] == 'resource' ? () => onDownloadItem(item) : null,
                );
              },
            );
          },
        ),
        if (totalCount > 0 && onPageChanged != null) ...[
          const SizedBox(height: 16),
          AppPaginationBar(
            currentPage: page,
            totalItems: totalCount,
            pageSize: pageSize,
            currentItemCount: items.length,
            pageSizes: const [6, 12, 24, 48],
            itemLabel: 'items',
            onPageChanged: onPageChanged!,
            onPageSizeChanged: onPageSizeChanged,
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
              leftNav,
              const SizedBox(height: 16),
              rightArea,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 256, child: leftNav),
            const SizedBox(width: 18),
            Expanded(child: rightArea),
          ],
        );
      },
    );
  }
}

class _ClassLeftSidebar extends StatefulWidget {
  final LmsPalette palette;
  final List<Map<String, dynamic>> classes;
  final List<Map<String, dynamic>> sections;
  final bool canSwitch;
  final String? initialClassId;
  final String? initialSectionId;
  final String activeNav;
  final int assignedCount;
  final void Function(String? classId, String? sectionId) onApply;
  final ValueChanged<String> onNavSelected;

  const _ClassLeftSidebar({
    required this.palette,
    required this.classes,
    required this.sections,
    required this.canSwitch,
    required this.initialClassId,
    required this.initialSectionId,
    required this.activeNav,
    required this.assignedCount,
    required this.onApply,
    required this.onNavSelected,
  });

  @override
  State<_ClassLeftSidebar> createState() => _ClassLeftSidebarState();
}

class _ClassLeftSidebarState extends State<_ClassLeftSidebar> {
  String? _draftClassId;
  String? _draftSectionId;

  @override
  void initState() {
    super.initState();
    _draftClassId = widget.initialClassId;
    _draftSectionId = widget.initialSectionId;
  }

  @override
  void didUpdateWidget(covariant _ClassLeftSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialClassId != oldWidget.initialClassId) _draftClassId = widget.initialClassId;
    if (widget.initialSectionId != oldWidget.initialSectionId) _draftSectionId = widget.initialSectionId;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final availableSections = _draftClassId == null
        ? widget.sections
        : widget.sections.where((s) => s['class_id']?.toString() == _draftClassId).toList();
    final safeClassVal = widget.classes.any((c) => c['id']?.toString() == _draftClassId) ? _draftClassId : null;
    final safeSectionVal = availableSections.any((s) => s['id']?.toString() == _draftSectionId) ? _draftSectionId : null;

    final navs = [
      ('my_class', Icons.home_work_rounded, 'My Class Content', null),
      ('assigned_by_teacher', Icons.assignment_ind_rounded, 'Assigned by Teacher', widget.assignedCount),
      ('class_resources', Icons.folder_copy_rounded, 'Class Resources', null),
      ('study_material', Icons.menu_book_rounded, 'Study Material', null),
      ('practice_revision', Icons.track_changes_rounded, 'Practice & Revision', null),
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Select Class & Section', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 10),
          Text('Class (Grade)', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          AppSearchableDropdownFormField<String?>.fromMenuItems(
            key: ValueKey('cs_cls_${safeClassVal ?? 'none'}'),
            initialValue: safeClassVal,
            enabled: widget.canSwitch,
            isDense: true,
            isExpanded: true,
            allowClear: widget.canSwitch,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: p.surfaceAlt,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
            ),
            items: [
              const DropdownMenuItem(value: null, child: Text('My Enrolled Class')),
              ...widget.classes.map((c) => DropdownMenuItem(value: c['id']?.toString(), child: Text(c['name']?.toString() ?? 'Class'))),
            ],
            onChanged: widget.canSwitch
                ? (v) => setState(() {
                      _draftClassId = v;
                      _draftSectionId = null;
                    })
                : null,
          ),
          const SizedBox(height: 10),
          Text('Section', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          AppSearchableDropdownFormField<String?>.fromMenuItems(
            key: ValueKey('cs_sec_${safeClassVal ?? 'none'}_${safeSectionVal ?? 'all'}'),
            initialValue: safeSectionVal,
            enabled: widget.canSwitch,
            isDense: true,
            isExpanded: true,
            allowClear: widget.canSwitch,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: p.surfaceAlt,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
            ),
            items: [
              const DropdownMenuItem(value: null, child: Text('All Sections')),
              ...availableSections.map((s) => DropdownMenuItem(value: s['id']?.toString(), child: Text(s['name']?.toString() ?? 'Section'))),
            ],
            onChanged: widget.canSwitch ? (v) => setState(() => _draftSectionId = v) : null,
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => widget.onApply(_draftClassId, _draftSectionId),
              style: ElevatedButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(vertical: 11),
              ),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
              label: const Text('Apply', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Material(
            color: Colors.transparent,
            child: Column(
              children: navs.map((n) {
                final active = widget.activeNav == n.$1;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    selected: active,
                    selectedTileColor: p.primary.withValues(alpha: 0.12),
                    leading: Icon(n.$2, size: 18, color: active ? p.primary : p.textMuted),
                    title: Text(
                      n.$3,
                      style: TextStyle(color: active ? p.primary : p.text, fontWeight: active ? FontWeight.w700 : FontWeight.w600, fontSize: 13),
                    ),
                    trailing: n.$4 != null
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: p.purple, borderRadius: BorderRadius.circular(999)),
                            child: Text('${n.$4}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                          )
                        : null,
                    onTap: () => widget.onNavSelected(n.$1),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
