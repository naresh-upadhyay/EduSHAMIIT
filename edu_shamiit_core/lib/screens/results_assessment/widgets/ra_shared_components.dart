import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../constants/app_fonts.dart';
import '../../../constants/student_colors.dart';
import '../../../providers/permission_provider.dart';
import '../../../utils/download_helper.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/ra_models.dart';

/// Shared byte-download helper across all Results & Assessment tabs.
Future<void> raSaveAndOpenBytes(String filename, List<int> bytes) =>
    getDownloadHelper().downloadBytes(bytes, filename);

/// Typography helper mapping R&A display and body styles cleanly onto EduSHAMIIT AppFonts.
class RaFonts {
  static TextStyle inter({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? height,
    double? letterSpacing,
  }) =>
      TextStyle(
        fontFamily: AppFonts.body,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  static TextStyle poppins({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? height,
    double? letterSpacing,
  }) =>
      TextStyle(
        fontFamily: AppFonts.heading,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );
}

class RaPalette {
  static const Color primary = Color(0xFF2563EB);
  static const Color primaryDark = Color(0xFF1D4ED8);
  static const Color purple = Color(0xFF7C3AED);
  static const Color indigo = Color(0xFF4F46E5);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFEF4444);
  static const Color cyan = Color(0xFF06B6D4);

  static const LinearGradient activeTabGrad = LinearGradient(
    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient purpleCtaGrad = LinearGradient(
    colors: [Color(0xFF6366F1), Color(0xFF7C3AED)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const List<Color> chartColors = [
    Color(0xFF10B981),
    Color(0xFF2563EB),
    Color(0xFF38BDF8),
    Color(0xFF8B5CF6),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
    Color(0xFFEF4444),
  ];
}

/// Adaptive theme tokens matching `Results and Assessment Screen` reference UI
/// while honoring EduSHAMIIT Dark & Light system themes.
class RaThemeColors {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color softSurface;
  final Color inputFill;
  final Color border;
  final Color blueBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  const RaThemeColors({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.softSurface,
    required this.inputFill,
    required this.border,
    required this.blueBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
  });

  factory RaThemeColors.of(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      return const RaThemeColors(
        isDark: true,
        bg: StudentColors.darkBackground,
        surface: StudentColors.darkSurface,
        softSurface: Color(0xFF263349),
        inputFill: Color(0xFF0F172A),
        border: StudentColors.darkBorder,
        blueBorder: Color(0xFF3B4D6B),
        textPrimary: StudentColors.darkText,
        textSecondary: StudentColors.darkText2,
        textMuted: Color(0xFF94A3B8),
      );
    }
    return const RaThemeColors(
      isDark: false,
      bg: Color(0xFFF4F7FC),
      surface: Color(0xFFFFFFFF),
      softSurface: Color(0xFFF0F5FF),
      inputFill: Color(0xFFF8FAFC),
      border: Color(0xFFE2E8F0),
      blueBorder: Color(0xFFDBEAFE),
      textPrimary: Color(0xFF0F172A),
      textSecondary: Color(0xFF475569),
      textMuted: Color(0xFF94A3B8),
    );
  }
}

class RaTabMeta {
  final String label;
  final IconData icon;
  final String subtitle;
  final String badgeTitle;
  final String badgeDesc;
  const RaTabMeta(
      this.label, this.icon, this.subtitle, this.badgeTitle, this.badgeDesc);
}

const kRaTabs = [
  RaTabMeta(
      'Evaluation',
      Icons.edit_note_rounded,
      'Evaluate, grade and manage results for Exams, Assignments, Projects and other assessments',
      'Evaluate • Analyze • Improve',
      'Flexible evaluation, accurate results, insightful analytics'),
  RaTabMeta(
      'Gradebook',
      Icons.menu_book_rounded,
      'Comprehensive gradebook to record, view and manage students\' marks, grades and progress',
      'Centralized Gradebook',
      'Marks, grades, assessment weightage & continuous progress'),
  RaTabMeta(
      'Moderation & Approval',
      Icons.verified_user_outlined,
      'Review, verify, moderate marks and approve results before publication',
      'Quality & Accuracy Control',
      'Ensure correct marks, grade calculation & policy compliance'),
  RaTabMeta(
      'Results & Reports',
      Icons.bar_chart_rounded,
      'View published results, generate report cards and detailed academic reports with analytics',
      'Comprehensive Reports',
      'Report cards, mark sheets, performance analytics & more'),
  RaTabMeta(
      'Publish Results',
      Icons.send_rounded,
      'Review, finalize and publish exam results to students, parents and stakeholders',
      'Publish • Notify • Share',
      'Release approved results, send notifications & generate PDFs'),
  RaTabMeta(
      'Revaluation / Appeal',
      Icons.sync_problem_rounded,
      'Manage student requests for revaluation, rechecking and result appeals with audit trail',
      'Fair & Transparent Review',
      'Handle revaluation, rechecking and result appeals'),
  RaTabMeta(
      'Analysis & Insights',
      Icons.trending_up_rounded,
      'Deep academic analysis, performance insights, learning gaps and actionable recommendations',
      'Data-Driven Academic Insights',
      'Identify trends, learning gaps & improve outcomes'),
  RaTabMeta(
      'Settings',
      Icons.settings_rounded,
      'Configure assessment rules, grading, result policies, workflows and revaluation settings',
      'Assessment Configuration',
      'Manage rules, grading, weightage, workflows & audit logs'),
  RaTabMeta(
      'Reports & Templates',
      Icons.design_services_rounded,
      'Visual Report Card & Academic Document Studio with themes, drag-and-drop builder, and PDF export',
      'Reports & Templates Studio',
      'Design institutional report cards, transcripts & certificates in full screen'),
];

const List<String> kRaTabPermissionKeys = [
  'results_assessment.screen.main.tab.evaluation.view',
  'results_assessment.screen.main.tab.gradebook.view',
  'results_assessment.screen.main.tab.moderation.view',
  'results_assessment.screen.main.tab.results_reports.view',
  'results_assessment.screen.main.tab.publish.view',
  'results_assessment.screen.main.tab.revaluation.view',
  'results_assessment.screen.main.tab.analysis.view',
  'results_assessment.screen.main.tab.settings.view',
  'results_assessment.screen.main.tab.studio.view',
];

class RaHeaderAndTabs extends ConsumerWidget {
  final int activeTab;
  final ValueChanged<int> onTabSelect;
  final String assessmentSource;
  final ValueChanged<String>? onSourceToggle;

  const RaHeaderAndTabs({
    super.key,
    required this.activeTab,
    required this.onTabSelect,
    this.assessmentSource = 'ALL',
    this.onSourceToggle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = RaThemeColors.of(context);
    final perm = ref.watch(permissionProvider);
    final visibleTabIndices = perm.isLoaded
        ? <int>[
            for (int i = 0; i < kRaTabs.length; i++)
              if (i >= kRaTabPermissionKeys.length ||
                  perm.canViewTab(kRaTabPermissionKeys[i]))
                i,
          ]
        : [for (int i = 0; i < kRaTabs.length; i++) i];
    final effectiveTab = visibleTabIndices.isNotEmpty &&
            !visibleTabIndices.contains(activeTab)
        ? visibleTabIndices.first
        : activeTab.clamp(0, kRaTabs.length - 1);
    final meta = kRaTabs[effectiveTab];
    final isWide = MediaQuery.of(context).size.width >= 960;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: LayoutBuilder(
              builder: (_, hdrBox) {
                final sourcePills = ((activeTab == 0 || activeTab == 1) &&
                        onSourceToggle != null)
                    ? Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _SourcePill(
                              label: 'All Sources',
                              active: assessmentSource == 'ALL',
                              grad: RaPalette.activeTabGrad,
                              onTap: () => onSourceToggle!('ALL')),
                          _SourcePill(
                              label: 'Exams / Assessments',
                              active: assessmentSource == 'EXAM',
                              grad: RaPalette.activeTabGrad,
                              onTap: () => onSourceToggle!('EXAM')),
                          _SourcePill(
                              label: 'Work Assignments',
                              active: assessmentSource == 'WORK_ASSIGNMENT',
                              grad: RaPalette.purpleCtaGrad,
                              onTap: () => onSourceToggle!('WORK_ASSIGNMENT')),
                        ],
                      )
                    : null;
                final canSingleRow =
                    hdrBox.maxWidth >= (sourcePills != null ? 1020.0 : 720.0);
                final titleBlock = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: RaPalette.amber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: RaPalette.amber.withValues(alpha: 0.35)),
                      ),
                      child: const Icon(Icons.fact_check_rounded,
                          color: RaPalette.amber, size: 22),
                    ),
                    const SizedBox(width: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: (hdrBox.maxWidth - 70).clamp(180.0, 360.0),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Results & Assessment',
                                style: RaFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: RaPalette.primary),
                              ),
                              if (activeTab > 0)
                                Text(
                                  '›  ${meta.label}',
                                  style: RaFonts.poppins(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: t.textPrimary),
                                ),
                            ],
                          ),
                          Text(
                            meta.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: RaFonts.inter(
                                fontSize: 11.5, color: t.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final descBadge = isWide
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 270),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                RaPalette.amber
                                    .withValues(alpha: t.isDark ? 0.18 : 0.10),
                                RaPalette.purple
                                    .withValues(alpha: t.isDark ? 0.16 : 0.08),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: RaPalette.amber.withValues(alpha: 0.25)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome_rounded,
                                  size: 15, color: RaPalette.amber),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(meta.badgeTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: RaFonts.poppins(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: t.textPrimary)),
                                    Text(meta.badgeDesc,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: RaFonts.inter(
                                            fontSize: 10,
                                            color: t.textSecondary)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : null;

                if (canSingleRow) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            titleBlock,
                            if (descBadge != null) ...[
                              const SizedBox(width: 14),
                              Flexible(child: descBadge),
                            ],
                          ],
                        ),
                      ),
                      if (sourcePills != null) ...[
                        const SizedBox(width: 12),
                        sourcePills,
                      ],
                    ],
                  );
                }

                return Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        titleBlock,
                        if (descBadge != null) descBadge,
                      ],
                    ),
                    if (sourcePills != null) sourcePills,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: visibleTabIndices.map((i) {
                final tab = kRaTabs[i];
                final active = i == effectiveTab;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => onTabSelect(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          gradient: active ? RaPalette.activeTabGrad : null,
                          color: active ? null : t.inputFill,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: active ? Colors.transparent : t.border),
                          boxShadow: active
                              ? [
                                  BoxShadow(
                                      color: RaPalette.primary
                                          .withValues(alpha: 0.25),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3))
                                ]
                              : null,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(tab.icon,
                                size: 15,
                                color: active ? Colors.white : t.textSecondary),
                            const SizedBox(width: 6),
                            Text(
                              tab.label,
                              style: RaFonts.inter(
                                fontSize: 12.5,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w600,
                                color: active ? Colors.white : t.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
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

class _SourcePill extends StatelessWidget {
  final String label;
  final bool active;
  final LinearGradient grad;
  final VoidCallback onTap;
  const _SourcePill(
      {required this.label,
      required this.active,
      required this.grad,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          gradient: active ? grad : null,
          color: active ? null : t.inputFill,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: active ? Colors.transparent : t.border),
        ),
        child: Text(
          label,
          style: RaFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active ? Colors.white : t.textSecondary,
          ),
        ),
      ),
    );
  }
}

class RaFilterBar extends StatelessWidget {
  final RaFilterOptions options;
  final String academicYear;
  final String termCode;
  final String className;
  final String sectionName;
  final String subjectName;
  final String assessmentTypeCode;
  final bool showSubjectFilter;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onApply;
  final VoidCallback onReset;
  final Function(
      {String? academicYear,
      String? termCode,
      String? className,
      String? sectionName,
      String? subjectName,
      String? assessmentTypeCode}) onFilterChange;

  const RaFilterBar({
    super.key,
    required this.options,
    required this.academicYear,
    required this.termCode,
    required this.className,
    required this.sectionName,
    required this.subjectName,
    required this.assessmentTypeCode,
    this.showSubjectFilter = true,
    required this.searchController,
    required this.onSearchChanged,
    required this.onApply,
    required this.onReset,
    required this.onFilterChange,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    final fyItems = options.financialYears.isNotEmpty
        ? options.financialYears
        : [const RaLookupOption(code: '2026-27', label: '2026-27')];
    final typeItems = [
      const RaLookupOption(code: 'ALL', label: 'All Assessment Types'),
      ...options.assessmentTypes.map((e) => RaLookupOption(
          code: (e['code'] ?? '').toString(),
          label: (e['label'] ?? '').toString())),
    ];
    final classItems = [
      'All Classes',
      ...options.classes.map((c) => c.label).toSet()
    ];
    final sectionItems = [
      'All',
      ...options.sections
          .where(
              (s) => className == 'All Classes' || (s.extra ?? '') == className)
          .map((s) => s.label)
          .toSet(),
    ];
    final subjectItems =
        options.subjectsFor(className, sectionName, academicYear: academicYear);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: AppSearchableDropdown<String>(
              label: 'Type',
              isExpanded: false,
              compact: true,
              value: typeItems.any((e) => e.code == assessmentTypeCode)
                  ? assessmentTypeCode
                  : 'ALL',
              items: typeItems.map((e) => e.code).toList(),
              itemLabel: (c) => typeItems
                  .firstWhere((e) => e.code == c,
                      orElse: () =>
                          const RaLookupOption(code: 'ALL', label: 'All'))
                  .label,
              onChanged: (v) {
                if (v != null) onFilterChange(assessmentTypeCode: v);
              },
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: AppSearchableDropdown<String>(
              label: 'AY',
              isExpanded: false,
              compact: true,
              value: fyItems.any((e) => e.code == academicYear)
                  ? academicYear
                  : fyItems.first.code,
              items: fyItems.map((e) => e.code).toList(),
              itemLabel: (c) => fyItems
                  .firstWhere((e) => e.code == c, orElse: () => fyItems.first)
                  .label,
              onChanged: (v) {
                if (v != null) onFilterChange(academicYear: v);
              },
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: AppSearchableDropdown<String>(
              label: 'Class',
              isExpanded: false,
              compact: true,
              value: classItems.contains(className) ? className : 'All Classes',
              items: classItems,
              itemLabel: (c) => c,
              onChanged: (v) {
                if (v != null) onFilterChange(className: v, sectionName: 'All');
              },
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200),
            child: AppSearchableDropdown<String>(
              label: 'Section',
              isExpanded: false,
              compact: true,
              value: sectionItems.contains(sectionName) ? sectionName : 'All',
              items: sectionItems,
              itemLabel: (c) => c,
              onChanged: (v) {
                if (v != null) onFilterChange(sectionName: v);
              },
            ),
          ),
          if (showSubjectFilter)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: AppSearchableDropdown<String>(
                label: 'Subject',
                isExpanded: false,
                compact: true,
                value: subjectItems.contains(subjectName)
                    ? subjectName
                    : 'All Subjects',
                items: subjectItems,
                itemLabel: (c) => c,
                onChanged: (v) {
                  if (v != null) onFilterChange(subjectName: v);
                },
              ),
            ),
          SizedBox(
            width: 210,
            height: 38,
            child: TextField(
              controller: searchController,
              onChanged: onSearchChanged,
              style: RaFonts.inter(fontSize: 12.5, color: t.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search name, ID, code...',
                hintStyle: RaFonts.inter(fontSize: 12, color: t.textMuted),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 17, color: t.textMuted),
                suffixIcon: searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 15),
                        onPressed: () {
                          searchController.clear();
                          onSearchChanged('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: t.inputFill,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: t.border)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: t.border)),
              ),
            ),
          ),
          ElevatedButton.icon(
            onPressed: onApply,
            icon: const Icon(Icons.filter_alt_rounded,
                size: 16, color: Colors.white),
            label: const Text('Apply',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5)),
            style: ElevatedButton.styleFrom(
              backgroundColor: RaPalette.purple,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
          OutlinedButton.icon(
            onPressed: onReset,
            icon: Icon(Icons.refresh_rounded, size: 15, color: t.textSecondary),
            label: Text('Clear Filters',
                style: TextStyle(color: t.textSecondary, fontSize: 12)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              side: BorderSide(color: t.border),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }
}

class RaKpiItem {
  final String label;
  final String value;
  final String? sub;
  final IconData icon;
  final Color color;
  const RaKpiItem(
      {required this.label,
      required this.value,
      this.sub,
      required this.icon,
      required this.color});
}

class RaKpiStrip extends StatelessWidget {
  final List<RaKpiItem> items;
  const RaKpiStrip({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1200
            ? math.min(items.length, 6)
            : (w >= 760 ? math.min(items.length, 3) : 2);
        final cardW = ((w - (cols - 1) * 12) / cols).clamp(150.0, 420.0);
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: items.map((k) {
            return Container(
              width: cardW,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: k.color.withValues(alpha: t.isDark ? 0.28 : 0.20)),
                boxShadow: [
                  BoxShadow(
                    color: k.color.withValues(alpha: t.isDark ? 0.08 : 0.06),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          k.color.withValues(alpha: 0.22),
                          k.color.withValues(alpha: 0.09),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(11),
                      border:
                          Border.all(color: k.color.withValues(alpha: 0.30)),
                    ),
                    child: Icon(k.icon, color: k.color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                k.value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: RaFonts.poppins(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    color: t.textPrimary,
                                    height: 1.15),
                              ),
                            ),
                            if (k.sub != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: k.color.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  k.sub!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RaFonts.inter(
                                      fontSize: 10,
                                      color: k.color,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          k.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RaFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: t.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class RaSectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color iconColor;
  final Widget? trailing;
  final Widget child;

  const RaSectionCard({
    super.key,
    required this.title,
    required this.icon,
    this.iconColor = RaPalette.primary,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: iconColor),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: RaFonts.poppins(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: t.textPrimary),
                    ),
                  ),
                ],
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 12),
          Material(color: Colors.transparent, child: child),
        ],
      ),
    );
  }
}

class RaStatusChip extends StatelessWidget {
  final String status;
  const RaStatusChip(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = status.toUpperCase();
    Color color = RaPalette.primary;
    if (s.contains('APPROV') ||
        s.contains('EVALUAT') ||
        s.contains('PASS') ||
        s == 'ACTIVE' ||
        s.contains('PUBLISH') ||
        s == 'SUCCESS') {
      color = RaPalette.emerald;
    } else if (s.contains('PEND') ||
        s.contains('REVIEW') ||
        s.contains('RETURN') ||
        s.contains('PROGRESS') ||
        s == 'DRAFT' ||
        s == 'WARNING') {
      color = RaPalette.amber;
    } else if (s.contains('FAIL') ||
        s.contains('REJECT') ||
        s.contains('ABSENT') ||
        s.contains('MALPRACTICE')) {
      color = RaPalette.rose;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        status.replaceAll('_', ' '),
        style: RaFonts.inter(
            fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class RaPaginationBar extends StatelessWidget {
  final int page;
  final int pageSize;
  final int totalCount;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onPageSizeChanged;

  const RaPaginationBar({
    super.key,
    required this.page,
    required this.pageSize,
    required this.totalCount,
    required this.onPageChanged,
    required this.onPageSizeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    final totalPages = math.max(1, (totalCount / pageSize).ceil());
    final safePage = page.clamp(1, totalPages);
    final start = totalCount == 0 ? 0 : ((safePage - 1) * pageSize) + 1;
    final end = math.min(totalCount, safePage * pageSize);

    int winStart = math.max(1, safePage - 2);
    final int winEnd = math.min(totalPages, winStart + 4);
    winStart = math.max(1, winEnd - 4);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: t.isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 680;
          final leftMeta = Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Showing $start – $end of $totalCount',
                style: RaFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: t.textSecondary),
              ),
              Text('•', style: TextStyle(color: t.textMuted)),
              Text('Per page:',
                  style: RaFonts.inter(fontSize: 12, color: t.textSecondary)),
              AppSearchableDropdown<int>(
                compact: true,
                isExpanded: false,
                value: pageSize,
                items: const [10, 20, 50, 100],
                itemLabel: (v) => '$v',
                onChanged: (v) {
                  if (v != null) onPageSizeChanged(v);
                },
              ),
            ],
          );

          final rightNav = Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _PgNavBtn(
                icon: Icons.first_page_rounded,
                tooltip: 'First Page',
                enabled: safePage > 1,
                onTap: () => onPageChanged(1),
              ),
              _PgNavBtn(
                icon: Icons.chevron_left_rounded,
                tooltip: 'Previous Page',
                enabled: safePage > 1,
                onTap: () => onPageChanged(safePage - 1),
              ),
              for (int p = winStart; p <= winEnd; p++)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onPageChanged(p),
                    child: Ink(
                      width: 32,
                      height: 30,
                      decoration: BoxDecoration(
                        gradient:
                            p == safePage ? RaPalette.activeTabGrad : null,
                        color: p == safePage ? null : t.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color:
                                p == safePage ? Colors.transparent : t.border),
                        boxShadow: p == safePage
                            ? [
                                BoxShadow(
                                    color: RaPalette.primary
                                        .withValues(alpha: 0.30),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2))
                              ]
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          '$p',
                          style: RaFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p == safePage ? Colors.white : t.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: t.border),
                ),
                child: Text(
                  'Page $safePage of $totalPages',
                  style: RaFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: t.textSecondary),
                ),
              ),
              _PgNavBtn(
                icon: Icons.chevron_right_rounded,
                tooltip: 'Next Page',
                enabled: safePage < totalPages,
                onTap: () => onPageChanged(safePage + 1),
              ),
              _PgNavBtn(
                icon: Icons.last_page_rounded,
                tooltip: 'Last Page',
                enabled: safePage < totalPages,
                onTap: () => onPageChanged(totalPages),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                leftMeta,
                const SizedBox(height: 8),
                rightNav,
              ],
            );
          }
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: leftMeta),
              const SizedBox(width: 12),
              rightNav,
            ],
          );
        },
      ),
    );
  }
}

/// Contextual Multi-Select Action Banner positioned right ABOVE grids when rows are checked.
class RaBulkActionBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onClear;
  final List<Widget> actions;

  const RaBulkActionBar({
    super.key,
    required this.selectedCount,
    required this.onClear,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    if (selectedCount <= 0) return const SizedBox.shrink();
    final t = RaThemeColors.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            RaPalette.primary.withValues(alpha: t.isDark ? 0.22 : 0.10),
            RaPalette.purple.withValues(alpha: t.isDark ? 0.18 : 0.08),
          ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: RaPalette.primary.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  gradient: RaPalette.activeTabGrad,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '$selectedCount Selected',
                  style: RaFonts.poppins(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white),
                ),
              ),
              TextButton.icon(
                onPressed: onClear,
                icon: const Icon(Icons.close_rounded, size: 15),
                label: const Text('Clear Selection'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: actions,
          ),
        ],
      ),
    );
  }
}

/// Reusable Visual Stepper Strip (Evaluation -> Moderation -> Approval -> Publish, etc.) used across Settings tabs.
class RaWorkflowStepsCard extends StatelessWidget {
  final String title;
  final List<String> steps;
  final List<Widget> footerControls;

  const RaWorkflowStepsCard({
    super.key,
    required this.title,
    required this.steps,
    this.footerControls = const [],
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    final colors = [
      RaPalette.emerald,
      RaPalette.primary,
      RaPalette.purple,
      RaPalette.amber,
      RaPalette.rose
    ];
    return RaSectionCard(
      title: title,
      icon: Icons.account_tree_rounded,
      iconColor: RaPalette.purple,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(steps.length, (i) {
                final c = colors[i % colors.length];
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: c.withValues(alpha: t.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: c.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 11,
                            backgroundColor: c,
                            child: Text('${i + 1}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700)),
                          ),
                          const SizedBox(width: 8),
                          Text(steps[i],
                              style: RaFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: t.textPrimary)),
                        ],
                      ),
                    ),
                    if (i < steps.length - 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(Icons.arrow_forward_rounded,
                            size: 16, color: t.textMuted),
                      ),
                  ],
                );
              }),
            ),
          ),
          if (footerControls.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...footerControls,
          ],
        ],
      ),
    );
  }
}

class _PgNavBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;
  const _PgNavBtn(
      {required this.icon,
      required this.tooltip,
      required this.enabled,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: enabled ? t.surface : t.inputFill,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: t.border),
          ),
          child: Icon(icon,
              size: 17,
              color: enabled
                  ? t.textPrimary
                  : t.textMuted.withValues(alpha: 0.45)),
        ),
      ),
    );
  }
}

/// Returns the matching column index for [DataTable.sortColumnIndex] or `null` if none match.
int? raSortColumnIndex(List<String?> colKeys, String activeSortBy) {
  final target = activeSortBy.toLowerCase();
  for (int i = 0; i < colKeys.length; i++) {
    final k = colKeys[i]?.toLowerCase();
    if (k != null && k == target) return i;
  }
  return null;
}

/// Natural numeric-aware comparator for local sortable grids (Settings rules, Analytics summaries, Previews).
int raCompareValues(dynamic a, dynamic b) {
  final sa = (a ?? '').toString().trim();
  final sb = (b ?? '').toString().trim();
  final na = num.tryParse(sa);
  final nb = num.tryParse(sb);
  if (na != null && nb != null) return na.compareTo(nb);
  return sa.toLowerCase().compareTo(sb.toLowerCase());
}

List<T> raSortedItems<T>(
    List<T> source, dynamic Function(T item) extractor, bool ascending) {
  final list = List<T>.from(source);
  list.sort((a, b) {
    final cmp = raCompareValues(extractor(a), extractor(b));
    return ascending ? cmp : -cmp;
  });
  return list;
}

/// Enterprise-styled DataTable wrapper with themed headers, crisp dividers, horizontal scrolling, and empty state.
class RaStyledTable extends StatelessWidget {
  final Widget child;
  final bool isEmpty;
  final String emptyMessage;
  final IconData emptyIcon;

  const RaStyledTable({
    super.key,
    required this.child,
    this.isEmpty = false,
    this.emptyMessage = 'No records match the current filters.',
    this.emptyIcon = Icons.inbox_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    if (isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 16),
        decoration: BoxDecoration(
          color: t.inputFill,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: t.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(emptyIcon, size: 32, color: t.textMuted),
            const SizedBox(height: 8),
            Text(
              emptyMessage,
              textAlign: TextAlign.center,
              style: RaFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: t.textMuted),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Theme(
          data: Theme.of(context).copyWith(
            dividerTheme: DividerThemeData(color: t.border, thickness: 0.8),
            dataTableTheme: DataTableThemeData(
              headingRowColor: WidgetStateProperty.all(
                  t.isDark ? const Color(0xFF131D31) : const Color(0xFFF1F5F9)),
              headingTextStyle: RaFonts.poppins(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: t.textSecondary),
              dataTextStyle:
                  RaFonts.inter(fontSize: 12.5, color: t.textPrimary),
              dataRowColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return RaPalette.primary
                      .withValues(alpha: t.isDark ? 0.16 : 0.08);
                }
                if (states.contains(WidgetState.hovered)) {
                  return RaPalette.primary.withValues(alpha: 0.05);
                }
                return null;
              }),
              horizontalMargin: 14,
              columnSpacing: 22,
              dividerThickness: 0.8,
            ),
          ),
          child: LayoutBuilder(
            builder: (_, box) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared local paginator for sub-grids (Settings tables, History lists) so every grid supports Per-Page & Page nav.
class RaLocalPaginatedView<T> extends StatefulWidget {
  final List<T> items;
  final Widget Function(List<T> pageItems) builder;
  final int initialPageSize;

  const RaLocalPaginatedView({
    super.key,
    required this.items,
    required this.builder,
    this.initialPageSize = 10,
  });

  @override
  State<RaLocalPaginatedView<T>> createState() =>
      _RaLocalPaginatedViewState<T>();
}

class _RaLocalPaginatedViewState<T> extends State<RaLocalPaginatedView<T>> {
  int _page = 1;
  late int _pageSize = widget.initialPageSize;

  @override
  void didUpdateWidget(covariant RaLocalPaginatedView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final maxPage = math.max(1, (widget.items.length / _pageSize).ceil());
    if (_page > maxPage) {
      _page = maxPage;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    final totalPages = math.max(1, (total / _pageSize).ceil());
    final safePage = _page.clamp(1, totalPages);
    final start = (safePage - 1) * _pageSize;
    final slice = start >= total
        ? <T>[]
        : widget.items.sublist(start, math.min(total, start + _pageSize));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.builder(slice),
        const SizedBox(height: 10),
        RaPaginationBar(
          page: safePage,
          pageSize: _pageSize,
          totalCount: total,
          onPageChanged: (p) => setState(() => _page = p),
          onPageSizeChanged: (ps) => setState(() {
            _pageSize = ps;
            _page = 1;
          }),
        ),
      ],
    );
  }
}

/// Adaptive split layout: side-by-side Row on desktop/wide tablet, cleanly stacked Column on narrow screens.
class RaResponsiveSplit extends StatelessWidget {
  final bool isWide;
  final int leftFlex;
  final int rightFlex;
  final Widget left;
  final Widget right;

  const RaResponsiveSplit({
    super.key,
    required this.isWide,
    this.leftFlex = 7,
    this.rightFlex = 3,
    required this.left,
    required this.right,
  });

  @override
  Widget build(BuildContext context) {
    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: leftFlex, child: left),
          const SizedBox(width: 14),
          Expanded(flex: rightFlex, child: right),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        left,
        const SizedBox(height: 14),
        right,
      ],
    );
  }
}

class RaDonutCard extends StatelessWidget {
  final String title;
  final String centerTop;
  final String centerBottom;
  final List<Map<String, dynamic>> slices; // keys: label/grade, count

  const RaDonutCard({
    super.key,
    required this.title,
    required this.centerTop,
    required this.centerBottom,
    required this.slices,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    final total = slices.fold<double>(
        0, (s, e) => s + (double.tryParse((e['count'] ?? 0).toString()) ?? 0));

    return RaSectionCard(
      title: title,
      icon: Icons.pie_chart_rounded,
      child: slices.isEmpty || total == 0
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                  child: Text('No distribution data available',
                      style:
                          RaFonts.inter(color: t.textMuted, fontSize: 12.5))),
            )
          : Row(
              children: [
                SizedBox(
                  width: 132,
                  height: 132,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          centerSpaceRadius: 42,
                          sectionsSpace: 2,
                          sections: List.generate(slices.length, (i) {
                            final val = double.tryParse(
                                    (slices[i]['count'] ?? 0).toString()) ??
                                0;
                            return PieChartSectionData(
                              value: val,
                              color: RaPalette.chartColors[
                                  i % RaPalette.chartColors.length],
                              radius: 18,
                              showTitle: false,
                            );
                          }),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(centerTop,
                              style: RaFonts.poppins(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: t.textPrimary)),
                          Text(centerBottom,
                              style: RaFonts.inter(
                                  fontSize: 10.5, color: t.textSecondary)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: List.generate(math.min(7, slices.length), (i) {
                      final label =
                          (slices[i]['label'] ?? slices[i]['grade'] ?? '')
                              .toString();
                      final cnt = double.tryParse(
                              (slices[i]['count'] ?? 0).toString()) ??
                          0;
                      final pct = total > 0
                          ? ((cnt / total) * 100).toStringAsFixed(1)
                          : '0.0';
                      final c = RaPalette
                          .chartColors[i % RaPalette.chartColors.length];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                    color: c, shape: BoxShape.circle)),
                            const SizedBox(width: 6),
                            Expanded(
                                child: Text(label,
                                    overflow: TextOverflow.ellipsis,
                                    style: RaFonts.inter(
                                        fontSize: 11.5,
                                        color: t.textSecondary))),
                            Text('${cnt.toInt()} ($pct%)',
                                style: RaFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: t.textPrimary)),
                          ],
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
    );
  }
}

class RaTrendCard extends StatelessWidget {
  final String title;
  final List<Map<String, dynamic>> points; // keys: term_code / label, avg_pct
  const RaTrendCard({super.key, required this.title, required this.points});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return RaSectionCard(
      title: title,
      icon: Icons.show_chart_rounded,
      iconColor: RaPalette.purple,
      child: points.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Center(
                  child: Text('No trend records available yet',
                      style:
                          RaFonts.inter(color: t.textMuted, fontSize: 12.5))),
            )
          : SizedBox(
              height: 150,
              child: LineChart(
                LineChartData(
                  minY: 0,
                  maxY: 100,
                  gridData: const FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: 25),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (val, _) {
                          final i = val.toInt();
                          if (i < 0 || i >= points.length) {
                            return const SizedBox.shrink();
                          }
                          final lbl = (points[i]['term_code'] ??
                                  points[i]['label'] ??
                                  '')
                              .toString();
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(lbl,
                                style: RaFonts.inter(
                                    fontSize: 10, color: t.textSecondary)),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: List.generate(
                        points.length,
                        (i) => FlSpot(
                            i.toDouble(),
                            double.tryParse(
                                    (points[i]['avg_pct'] ?? 0).toString()) ??
                                0),
                      ),
                      isCurved: true,
                      color: RaPalette.purple,
                      barWidth: 3,
                      belowBarData: BarAreaData(
                          show: true,
                          color: RaPalette.purple.withValues(alpha: 0.14)),
                      dotData: const FlDotData(show: true),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
