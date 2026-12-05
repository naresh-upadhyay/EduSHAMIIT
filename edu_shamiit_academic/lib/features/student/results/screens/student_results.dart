import 'dart:math' as math;
import 'package:edu_shamiit_academic/core/providers/student_providers.dart';
import 'package:edu_shamiit_academic/shared/widgets/nav_helper.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart'
    show RaStudentParentPortalView;
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class StudentResults extends ConsumerStatefulWidget {
  const StudentResults({super.key});

  @override
  ConsumerState<StudentResults> createState() => _StudentResultsState();
}

class _StudentResultsState extends ConsumerState<StudentResults> {
  int _activeTab = 0; // 0: Overview, 1: All Evaluations, 2: Exams & Practicals, 3: Homework & Work, 4: Official Report Cards & Appeals
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(studentResultsPortalProvider.notifier).fetchPortal();
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Color _cardBg(bool isDark) => isDark ? const Color(0xFF111827) : Colors.white;
  Color _canvasBg(bool isDark) =>
      isDark ? const Color(0xFF090D16) : const Color(0xFFF8FAFC);
  Color _borderCol(bool isDark) =>
      isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0);
  Color _txtPrimary(bool isDark) =>
      isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color _txtSecondary(bool isDark) =>
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  Color _pctColor(double pct) {
    if (pct >= 75) return const Color(0xFF10B981);
    if (pct >= 60) return const Color(0xFF2563EB);
    if (pct >= 40) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  Color _categoryColor(String group) {
    switch (group.toUpperCase()) {
      case 'EXAM':
        return const Color(0xFF4F46E5);
      case 'HOMEWORK':
      case 'WORK_ASSIGNMENT':
        return const Color(0xFF10B981);
      case 'PRACTICAL_PROJECT':
        return const Color(0xFF8B5CF6);
      default:
        return const Color(0xFF0EA5E9);
    }
  }

  String _categoryBadge(String group) {
    switch (group.toUpperCase()) {
      case 'EXAM':
        return 'Exam';
      case 'HOMEWORK':
      case 'WORK_ASSIGNMENT':
        return 'Assignment / HW';
      case 'PRACTICAL_PROJECT':
        return 'Practical / Project';
      default:
        return 'Assessment';
    }
  }

  IconData _subjectIcon(String name) {
    final s = name.toLowerCase();
    if (s.contains('math')) return Icons.functions_rounded;
    if (s.contains('phys')) return Icons.bolt_rounded;
    if (s.contains('chem')) return Icons.science_rounded;
    if (s.contains('bio')) return Icons.biotech_rounded;
    if (s.contains('comp') || s.contains('cs') || s.contains('code')) {
      return Icons.computer_rounded;
    }
    if (s.contains('eng') || s.contains('lit')) return Icons.menu_book_rounded;
    if (s.contains('hist') || s.contains('soc')) return Icons.public_rounded;
    return Icons.school_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(studentResultsPortalProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 1080;
    final isCompact = width < 720;

    if (state.isLoading && state.summary.isEmpty) {
      return Scaffold(
        backgroundColor: _canvasBg(isDark),
        body: const Center(
          child: CircularProgressIndicator(color: Color(0xFF4F46E5)),
        ),
      );
    }

    if (state.error != null && state.summary.isEmpty) {
      return _buildErrorView(state.error!, isDark);
    }

    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: Column(
        children: [
          _buildTopSaasHeader(state, isDark, isCompact),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () =>
                  ref.read(studentResultsPortalProvider.notifier).fetchPortal(),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 14 : 24,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeroAndKpis(state, isDark, isDesktop, isCompact),
                    const SizedBox(height: 20),
                    _buildWorkspaceTabs(state, isDark, isCompact),
                    const SizedBox(height: 18),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: _buildTabContent(state, isDark, isDesktop, isCompact),
                    ),
                    const SizedBox(height: 36),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView(String error, bool isDark) {
    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderCol(isDark)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.error_outline_rounded,
                    size: 36, color: Color(0xFFEF4444)),
              ),
              const SizedBox(height: 16),
              Text(
                'Unable to Load Results Portal',
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _txtPrimary(isDark),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: _txtSecondary(isDark)),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => ref
                    .read(studentResultsPortalProvider.notifier)
                    .fetchPortal(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry Sync'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. TOP SAAS HEADER BAR + ACADEMIC YEAR / TERM CONTEXT FILTERS
  // ===========================================================================
  Widget _buildTopSaasHeader(
      StudentResultsPortalState state, bool isDark, bool isCompact) {
    final showBack = shouldShowScreenBackButton(context);
    final shellBar = hasShellTopBar(context);

    final years = <String>{
      'ALL',
      ...(state.filters['academic_years'] as List? ?? []).map((e) => e.toString()),
    }.toList();
    final terms = <String>{
      'ALL',
      ...(state.filters['terms'] as List? ?? []).map((e) => e.toString()),
    }.toList();

    return Container(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 14 : 24,
        shellBar ? 10 : Responsive.headerTopPadding(context) + 4,
        isCompact ? 14 : 24,
        shellBar ? 10 : 16,
      ),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        border: Border(bottom: BorderSide(color: _borderCol(isDark))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (showBack)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton(
                    icon: Icon(Icons.arrow_back_ios_new_rounded,
                        size: 18, color: _txtPrimary(isDark)),
                    onPressed: () => safeGoBack(context, '/student/dashboard'),
                  ),
                ),
              if (!shellBar) ...[
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(Icons.analytics_rounded,
                      color: Colors.white, size: 22),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!shellBar) ...[
                      Text(
                        'Academic Performance & Results',
                        style: TextStyle(
                          fontFamily: AppFonts.heading,
                          fontSize: isCompact ? 18 : 22,
                          fontWeight: FontWeight.w800,
                          color: _txtPrimary(isDark),
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      'Unified grades from Examinations, Homework, Work Assignments & Report Cards',
                      style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                      maxLines: isCompact ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!isCompact) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 136,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        years.contains(state.academicYear) ? state.academicYear : 'ALL',
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      filled: true,
                      fillColor: _canvasBg(isDark),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    items: years
                        .map((y) => DropdownMenuItem(
                            value: y,
                            child: Text(
                              y == 'ALL' ? 'All Years' : y,
                              style: const TextStyle(fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            )))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(academicYear: v, page: 1);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 136,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        terms.contains(state.termCode) ? state.termCode : 'ALL',
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      filled: true,
                      fillColor: _canvasBg(isDark),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    items: terms
                        .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(
                              t == 'ALL' ? 'All Terms' : t.replaceAll('_', ' '),
                              style: const TextStyle(fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            )))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(termCode: v, page: 1);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: () => setState(() => _activeTab = 4),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.verified_rounded, size: 17),
                  label: const Text('Report Cards'),
                ),
              ],
              const SizedBox(width: 8),
              Tooltip(
                message: 'Refresh Academic Data',
                child: IconButton(
                  onPressed: () =>
                      ref.read(studentResultsPortalProvider.notifier).fetchPortal(),
                  style: IconButton.styleFrom(
                    backgroundColor: isDark
                        ? const Color(0xFF1F2937)
                        : const Color(0xFFF1F5F9),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: state.isLoading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(Icons.refresh_rounded,
                          size: 20, color: _txtPrimary(isDark)),
                ),
              ),
            ],
          ),
          if (isCompact) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        years.contains(state.academicYear) ? state.academicYear : 'ALL',
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      filled: true,
                      fillColor: _canvasBg(isDark),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    items: years
                        .map((y) => DropdownMenuItem(
                            value: y,
                            child: Text(
                              y == 'ALL' ? 'All Years' : y,
                              style: const TextStyle(fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            )))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(academicYear: v, page: 1);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        terms.contains(state.termCode) ? state.termCode : 'ALL',
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      filled: true,
                      fillColor: _canvasBg(isDark),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    items: terms
                        .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(
                              t == 'ALL' ? 'All Terms' : t.replaceAll('_', ' '),
                              style: const TextStyle(fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                            )))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(termCode: v, page: 1);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => setState(() => _activeTab = 4),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_rounded, size: 15),
                      SizedBox(width: 4),
                      Text('Reports', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 2. HERO OVERALL PERFORMANCE RING + 5 KPI TILES
  // ===========================================================================
  Widget _buildHeroAndKpis(StudentResultsPortalState state, bool isDark,
      bool isDesktop, bool isCompact) {
    final s = state.summary;
    final hasResults = s['has_results'] == true;
    final combinedAvg = (s['combined_avg'] as num? ?? 0.0).toDouble();
    final overallGrade = s['overall_grade']?.toString() ?? 'N/A';
    final overallGpa = (s['overall_gpa'] as num? ?? 0.0).toDouble();
    final passRate = (s['pass_rate'] as num? ?? 0.0).toDouble();
    final distinctions = (s['distinction_count'] as num? ?? 0).toInt();

    final examAvg = (s['exams_avg'] as num? ?? 0.0).toDouble();
    final examCnt = (s['exams_count'] as num? ?? 0).toInt();
    final examObt = (s['exams_obtained'] as num? ?? 0).toDouble();
    final examMax = (s['exams_max'] as num? ?? 0).toDouble();

    final hwAvg = (s['homework_avg'] as num? ?? 0.0).toDouble();
    final hwCnt = (s['homework_count'] as num? ?? 0).toInt();
    final hwObt = (s['homework_obtained'] as num? ?? 0).toDouble();
    final hwMax = (s['homework_max'] as num? ?? 0).toDouble();

    final pracAvg = (s['practical_avg'] as num? ?? 0.0).toDouble();
    final pracCnt = (s['practical_count'] as num? ?? 0).toInt();

    final officialCnt =
        (s['published_report_cards_count'] as num? ?? 0).toInt();
    final bestRank = (s['best_rank'] as num?)?.toInt();
    final xpEarned = (s['xp_earned'] as num? ?? 0).toInt();
    final pendingHw = (s['pending_assignments'] as num? ?? 0).toInt();
    final awaitingExam = (s['awaiting_exam_results'] as num? ?? 0).toInt();
    final strongest = s['strongest_subject'] is Map
        ? Map<String, dynamic>.from(s['strongest_subject'])
        : null;

    final heroCard = Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E1B4B), const Color(0xFF0F172A)]
              : [
                  const Color(0xFF312E81),
                  const Color(0xFF4F46E5),
                  const Color(0xFF6D28D9)
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color:
                const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.25 : 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 96,
                height: 96,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 90,
                      height: 90,
                      child: CustomPaint(
                        painter: _ScoreRingPainter(
                          progress: hasResults
                              ? (combinedAvg / 100.0).clamp(0.0, 1.0)
                              : 0.0,
                          trackColor: Colors.white.withValues(alpha: 0.18),
                          progressColor: hasResults
                              ? (combinedAvg >= 75
                                  ? const Color(0xFF34D399)
                                  : (combinedAvg >= 50
                                      ? const Color(0xFF60A5FA)
                                      : const Color(0xFFFBBF24)))
                              : Colors.white38,
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          hasResults
                              ? '${combinedAvg.toStringAsFixed(1)}%'
                              : '--',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            fontFamily: AppFonts.heading,
                          ),
                        ),
                        Text(
                          hasResults ? 'GRADE $overallGrade' : 'NO DATA',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        hasResults
                            ? 'COMPOSITE GPA ${overallGpa.toStringAsFixed(1)}'
                            : 'AWAITING EVALUATIONS',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      !hasResults
                          ? 'Complete exams or assignments to see your score analytics'
                          : (strongest != null
                              ? 'Top Subject: ${strongest['subject_name']} (${strongest['percentage']}%)'
                              : '${s['total_graded']} Graded Evaluations'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFamily: AppFonts.heading,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$distinctions Distinction(s) • $passRate% Pass Rate across all academic activities',
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                Text(
                  'Pending Work: $pendingHw',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
                Text(
                  'Awaiting Exam Results: $awaitingExam',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final kpis = [
      _ResultKpi(
        title: 'Exams & Tests Avg',
        value: examCnt > 0 ? '${examAvg.toStringAsFixed(1)}%' : '--',
        sub: examCnt > 0
            ? '${examObt.toStringAsFixed(0)}/${examMax.toStringAsFixed(0)} ($examCnt graded)'
            : 'No published exam scores yet',
        icon: Icons.assignment_turned_in_rounded,
        color: const Color(0xFF4F46E5),
        onTap: () => _jumpToEvaluations(source: 'EXAM', tabIndex: 2),
      ),
      _ResultKpi(
        title: 'Homework & Work',
        value: hwCnt > 0 ? '${hwAvg.toStringAsFixed(1)}%' : '--',
        sub: hwCnt > 0
            ? '${hwObt.toStringAsFixed(0)}/${hwMax.toStringAsFixed(0)} ($hwCnt graded)'
            : 'No graded assignments yet',
        icon: Icons.task_alt_rounded,
        color: const Color(0xFF10B981),
        onTap: () => _jumpToEvaluations(source: 'HOMEWORK', tabIndex: 3),
      ),
      _ResultKpi(
        title: 'Practicals & Projects',
        value: pracCnt > 0 ? '${pracAvg.toStringAsFixed(1)}%' : '--',
        sub: pracCnt > 0
            ? '$pracCnt lab / project evaluation(s)'
            : 'None evaluated yet',
        icon: Icons.science_rounded,
        color: const Color(0xFF8B5CF6),
        onTap: () =>
            _jumpToEvaluations(source: 'PRACTICAL_PROJECT', tabIndex: 1),
      ),
      _ResultKpi(
        title: 'Official Report Cards',
        value: '$officialCnt',
        sub: bestRank != null
            ? 'Best Class Rank: #$bestRank'
            : 'Published by Exam Cell',
        icon: Icons.workspace_premium_rounded,
        color: const Color(0xFF2563EB),
        onTap: () => setState(() => _activeTab = 4),
      ),
      _ResultKpi(
        title: 'Academic XP Earned',
        value: '+$xpEarned XP',
        sub: 'From exams, homework & achievements',
        icon: Icons.stars_rounded,
        color: const Color(0xFFF59E0B),
        onTap: () => context.go('/student/leaderboard'),
      ),
    ];

    Widget kpiCard(_ResultKpi k) {
      return InkWell(
        onTap: k.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _borderCol(isDark)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.025),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      k.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _txtSecondary(isDark),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: k.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(k.icon, size: 17, color: k.color),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                k.value,
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: _txtPrimary(isDark),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                k.sub,
                style: TextStyle(fontSize: 11.5, color: _txtSecondary(isDark)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 410, child: heroCard),
          const SizedBox(width: 16),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final itemW = (constraints.maxWidth - 28) / 3;
                return Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: kpis
                      .map((k) => SizedBox(width: itemW, child: kpiCard(k)))
                      .toList(),
                );
              },
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        heroCard,
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth > 620 ? 3 : 2;
            final itemW = (constraints.maxWidth - (12 * (cols - 1))) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: kpis
                  .map((k) => SizedBox(width: itemW, child: kpiCard(k)))
                  .toList(),
            );
          },
        ),
      ],
    );
  }

  void _jumpToEvaluations({String source = 'ALL', int tabIndex = 1}) {
    setState(() => _activeTab = tabIndex);
    ref
        .read(studentResultsPortalProvider.notifier)
        .fetchPortal(sourceFilter: source, page: 1);
  }

  // ===========================================================================
  // 3. SEGMENTED WORKSPACE TABS
  // ===========================================================================
  Widget _buildWorkspaceTabs(
      StudentResultsPortalState state, bool isDark, bool isCompact) {
    final s = state.summary;
    final tabs = [
      (0, 'Performance Overview', Icons.insights_rounded, null),
      (
        1,
        'All Evaluations',
        Icons.table_chart_rounded,
        (s['total_graded'] as num?)?.toInt()
      ),
      (2, 'Exams & Tests', Icons.quiz_rounded, (s['exams_count'] as num?)?.toInt()),
      (
        3,
        'Homework & Assignments',
        Icons.assignment_rounded,
        (s['homework_count'] as num?)?.toInt()
      ),
      (
        4,
        'Official Report Cards & Appeals',
        Icons.verified_user_rounded,
        (s['published_report_cards_count'] as num?)?.toInt()
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF111827)
            : const Color(0xFFE2E8F0).withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: tabs.map((t) {
            final selected = _activeTab == t.$1;
            return Padding(
              padding: const EdgeInsets.only(right: 4),
              child: InkWell(
                onTap: () {
                  setState(() => _activeTab = t.$1);
                  if (t.$1 == 1) {
                    ref
                        .read(studentResultsPortalProvider.notifier)
                        .fetchPortal(sourceFilter: 'ALL', page: 1);
                  } else if (t.$1 == 2) {
                    ref
                        .read(studentResultsPortalProvider.notifier)
                        .fetchPortal(sourceFilter: 'EXAM', page: 1);
                  } else if (t.$1 == 3) {
                    ref
                        .read(studentResultsPortalProvider.notifier)
                        .fetchPortal(sourceFilter: 'HOMEWORK', page: 1);
                  }
                },
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 12 : 15,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? (isDark ? const Color(0xFF4F46E5) : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: selected && !isDark
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        t.$3,
                        size: 16,
                        color: selected
                            ? (isDark
                                ? Colors.white
                                : const Color(0xFF4F46E5))
                            : _txtSecondary(isDark),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t.$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? (isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A))
                              : _txtSecondary(isDark),
                        ),
                      ),
                      if (t.$4 != null && t.$4! > 0) ...[
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF4F46E5)
                                .withValues(alpha: isDark ? 0.45 : 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${t.$4}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: selected && isDark
                                  ? Colors.white
                                  : const Color(0xFF4F46E5),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildTabContent(StudentResultsPortalState state, bool isDark,
      bool isDesktop, bool isCompact) {
    switch (_activeTab) {
      case 0:
        return _buildOverviewTab(state, isDark, isDesktop);
      case 1:
      case 2:
      case 3:
        return _buildEvaluationsGridTab(state, isDark, isCompact);
      case 4:
        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderCol(isDark)),
          ),
          child: const RaStudentParentPortalView(),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  // ===========================================================================
  // TAB 0: SUBJECT MATRIX + CATEGORY BREAKDOWN + TERM PROGRESSION
  // ===========================================================================
  Widget _buildOverviewTab(
      StudentResultsPortalState state, bool isDark, bool isDesktop) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSubjectMatrixSection(state, isDark),
        const SizedBox(height: 18),
        _buildTrendsAndCategoriesRow(state, isDark, isDesktop),
      ],
    );
  }

  Widget _buildSubjectMatrixSection(
      StudentResultsPortalState state, bool isDark) {
    final subjects = state.subjectWise;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Subject-Wise Performance Matrix',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _txtPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Combined score across Exams, Homework, Work Assignments & Practicals per subject',
                      style: TextStyle(
                          fontSize: 12.5, color: _txtSecondary(isDark)),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () => _jumpToEvaluations(source: 'ALL', tabIndex: 1),
                icon: const Icon(Icons.list_alt_rounded, size: 17),
                label: const Text('View All Marks'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (subjects.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                children: [
                  Icon(Icons.analytics_outlined,
                      size: 40, color: _txtSecondary(isDark)),
                  const SizedBox(height: 8),
                  Text(
                    'No Subject Analytics Available Yet',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: _txtPrimary(isDark)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Subject scores appear automatically as teachers evaluate exams, homework, and assignments.',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 1050
                    ? 3
                    : (constraints.maxWidth >= 660 ? 2 : 1);
                final cardW =
                    (constraints.maxWidth - (14 * (cols - 1))) / cols;
                return Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: subjects.map((sub) {
                    final name = sub['subject_name']?.toString() ?? 'Subject';
                    final pct = (sub['percentage'] as num? ?? 0).toDouble();
                    final grade = sub['grade']?.toString() ?? 'N/A';
                    final obt = (sub['obtained_marks'] as num? ?? 0).toDouble();
                    final mx = (sub['max_marks'] as num? ?? 0).toDouble();
                    final examPct = (sub['exam_pct'] as num?)?.toDouble();
                    final hwPct = (sub['hw_pct'] as num?)?.toDouble();
                    final pracPct = (sub['practical_pct'] as num?)?.toDouble();
                    final stColor = _pctColor(pct);

                    return InkWell(
                      onTap: () {
                        setState(() => _activeTab = 1);
                        ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(
                                sourceFilter: 'ALL', subjectName: name, page: 1);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: cardW,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _canvasBg(isDark),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderCol(isDark)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: stColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(_subjectIcon(name),
                                      size: 18, color: stColor),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: TextStyle(
                                          fontFamily: AppFonts.heading,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: _txtPrimary(isDark),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        '${obt.toStringAsFixed(0)}/${mx.toStringAsFixed(0)} marks • ${sub['items_count']} items',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: _txtSecondary(isDark)),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: stColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    '${pct.toStringAsFixed(1)}% ($grade)',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: stColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: (pct / 100.0).clamp(0.0, 1.0),
                                minHeight: 7,
                                backgroundColor: stColor.withValues(alpha: 0.14),
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(stColor),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (examPct != null)
                                  _miniPill(
                                      'Exams ${examPct.toStringAsFixed(0)}%',
                                      const Color(0xFF4F46E5)),
                                if (hwPct != null)
                                  _miniPill('HW ${hwPct.toStringAsFixed(0)}%',
                                      const Color(0xFF10B981)),
                                if (pracPct != null)
                                  _miniPill(
                                      'Lab ${pracPct.toStringAsFixed(0)}%',
                                      const Color(0xFF8B5CF6)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _miniPill(String text, Color c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c),
      ),
    );
  }

  Widget _buildTrendsAndCategoriesRow(
      StudentResultsPortalState state, bool isDark, bool isDesktop) {
    final categoryCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Performance by Assessment Source',
            style: TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Compare your score consistency across Exams, Assignments & Labs',
            style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
          ),
          const SizedBox(height: 16),
          ...state.categoryBreakdown.map((c) {
            final pct = (c['avg_pct'] as num? ?? 0).toDouble();
            final cnt = (c['count'] as num? ?? 0).toInt();
            final code = c['code']?.toString() ?? 'EXAM';
            final col = _categoryColor(code);
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${c['category']} ($cnt)',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _txtPrimary(isDark)),
                      ),
                      Text(
                        cnt > 0 ? '${pct.toStringAsFixed(1)}%' : '--',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: col),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: (pct / 100.0).clamp(0.0, 1.0),
                      minHeight: 8,
                      backgroundColor: col.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(col),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );

    final termCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Term Progression & Grade Mix',
            style: TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Term-by-term score trajectory and grade counts',
            style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
          ),
          const SizedBox(height: 16),
          if (state.termTrend.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text('No term progression recorded yet.',
                  style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark))),
            )
          else
            Column(
              children: state.termTrend.map((t) {
                final pct = (t['pct'] as num? ?? 0).toDouble();
                final col = _pctColor(pct);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 90,
                        child: Text(
                          t['label']?.toString() ?? '',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _txtPrimary(isDark)),
                        ),
                      ),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: (pct / 100.0).clamp(0.0, 1.0),
                            minHeight: 9,
                            backgroundColor: col.withValues(alpha: 0.14),
                            valueColor: AlwaysStoppedAnimation<Color>(col),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '${pct.toStringAsFixed(1)}%',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: col),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          if (state.gradeDistribution.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: state.gradeDistribution.map((g) {
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Text(
                    '${g['grade']}: ${g['count']}',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _txtPrimary(isDark)),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: categoryCard),
          const SizedBox(width: 18),
          Expanded(child: termCard),
        ],
      );
    }

    return Column(
      children: [
        categoryCard,
        const SizedBox(height: 16),
        termCard,
      ],
    );
  }

  // ===========================================================================
  // TABS 1 / 2 / 3: SEARCHABLE & FILTERABLE EVALUATIONS DATA GRID
  // ===========================================================================
  Widget _buildEvaluationsGridTab(
      StudentResultsPortalState state, bool isDark, bool isCompact) {
    final subjects = <String>[
      '',
      ...(state.filters['subjects'] as List? ?? []).map((e) => e.toString()),
    ];
    final pagination = state.pagination;
    final totalCount =
        (pagination['total_count'] as num? ?? state.items.length).toInt();
    final page = (pagination['page'] as num? ?? state.page).toInt();
    final totalPages = (pagination['total_pages'] as num? ?? 1).toInt();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isCompact ? double.infinity : 260,
                child: TextField(
                  controller: _searchCtrl,
                  onSubmitted: (v) => ref
                      .read(studentResultsPortalProvider.notifier)
                      .fetchPortal(search: v, page: 1),
                  decoration: InputDecoration(
                    hintText: 'Search exam, assignment, subject, remarks...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    isDense: true,
                    filled: true,
                    fillColor: _canvasBg(isDark),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: state.sourceFilter,
                  decoration: InputDecoration(
                    labelText: 'Category',
                    isDense: true,
                    filled: true,
                    fillColor: _canvasBg(isDark),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'ALL',
                        child: Text('All Categories',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'EXAM',
                        child: Text('Exams & Tests',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'HOMEWORK',
                        child: Text('Homework & Work',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'PRACTICAL_PROJECT',
                        child: Text('Practicals & Projects',
                            overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      ref
                          .read(studentResultsPortalProvider.notifier)
                          .fetchPortal(sourceFilter: v, page: 1);
                    }
                  },
                ),
              ),
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: subjects.contains(state.subjectName)
                      ? state.subjectName
                      : '',
                  decoration: InputDecoration(
                    labelText: 'Subject',
                    isDense: true,
                    filled: true,
                    fillColor: _canvasBg(isDark),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  items: subjects
                      .map((s) => DropdownMenuItem(
                            value: s,
                            child: Text(s.isEmpty ? 'All Subjects' : s,
                                overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      ref
                          .read(studentResultsPortalProvider.notifier)
                          .fetchPortal(subjectName: v, page: 1);
                    }
                  },
                ),
              ),
              if (state.sourceFilter != 'ALL' ||
                  state.subjectName.isNotEmpty ||
                  state.searchQuery.isNotEmpty)
                TextButton.icon(
                  onPressed: () {
                    _searchCtrl.clear();
                    ref
                        .read(studentResultsPortalProvider.notifier)
                        .fetchPortal(
                          sourceFilter: 'ALL',
                          subjectName: '',
                          search: '',
                          page: 1,
                        );
                  },
                  icon: const Icon(Icons.filter_alt_off_rounded, size: 17),
                  label: const Text('Reset Filters'),
                ),
            ],
          ),
          const SizedBox(height: 16),

          if (state.items.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                children: [
                  Icon(Icons.assignment_late_outlined,
                      size: 40, color: _txtSecondary(isDark)),
                  const SizedBox(height: 10),
                  Text(
                    'No Graded Evaluations Match Your Filters',
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _txtPrimary(isDark),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Try clearing filters or wait for upcoming published exam/homework grades.',
                    style:
                        TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: isCompact
                      ? 840
                      : math.max(920, MediaQuery.of(context).size.width - 110),
                ),
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(_canvasBg(isDark)),
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 72,
                  columnSpacing: 20,
                  columns: [
                    DataColumn(label: Text('EVALUATION', style: _hdr(isDark))),
                    DataColumn(label: Text('CATEGORY', style: _hdr(isDark))),
                    DataColumn(label: Text('SUBJECT', style: _hdr(isDark))),
                    DataColumn(label: Text('SCORE', style: _hdr(isDark))),
                    DataColumn(label: Text('GRADE', style: _hdr(isDark))),
                    DataColumn(label: Text('DATE', style: _hdr(isDark))),
                    DataColumn(label: Text('ACTION', style: _hdr(isDark))),
                  ],
                  rows: state.items
                      .map((it) => _buildEvaluationRow(it, isDark))
                      .toList(),
                ),
              ),
            ),

          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing ${state.items.length} of $totalCount evaluated records (Page $page of $totalPages)',
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: page > 1
                        ? () => ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(page: page - 1)
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: page < totalPages
                        ? () => ref
                            .read(studentResultsPortalProvider.notifier)
                            .fetchPortal(page: page + 1)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  TextStyle _hdr(bool isDark) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.6,
        color: _txtSecondary(isDark),
      );

  DataRow _buildEvaluationRow(Map<String, dynamic> it, bool isDark) {
    final grp = it['category_group']?.toString() ?? 'EXAM';
    final catCol = _categoryColor(grp);
    final pct = (it['percentage'] as num? ?? 0).toDouble();
    final obt = (it['obtained_marks'] as num? ?? 0).toDouble();
    final mx = (it['max_marks'] as num? ?? 100).toDouble();
    final grade = it['grade']?.toString() ?? 'N/A';
    final gCol = _pctColor(pct);
    final examId = it['exam_id']?.toString();
    final canReview = it['can_review_exam'] == true &&
        examId != null &&
        examId.isNotEmpty;

    return DataRow(
      cells: [
        DataCell(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 250),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  it['title']?.toString() ?? 'Assessment',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _txtPrimary(isDark),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${it['type_label'] ?? ''} • ${(it['term_code']?.toString() ?? 'TERM 1').replaceAll('_', ' ')}',
                  style: TextStyle(fontSize: 11, color: _txtSecondary(isDark)),
                ),
              ],
            ),
          ),
        ),
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: catCol.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _categoryBadge(grp),
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: catCol),
            ),
          ),
        ),
        DataCell(
          Text(
            it['subject_name']?.toString() ?? 'General',
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _txtPrimary(isDark)),
          ),
        ),
        DataCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${obt.toStringAsFixed(1)} / ${mx.toStringAsFixed(0)}',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _txtPrimary(isDark)),
              ),
              Text(
                '${pct.toStringAsFixed(1)}%',
                style: TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w700, color: gCol),
              ),
            ],
          ),
        ),
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: gCol.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: gCol.withValues(alpha: 0.28)),
            ),
            child: Text(
              grade,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800, color: gCol),
            ),
          ),
        ),
        DataCell(
          Text(
            it['formatted_date']?.toString() ?? '-',
            style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
          ),
        ),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'View Marks Breakdown & Remarks',
                icon: const Icon(Icons.visibility_outlined,
                    size: 18, color: Color(0xFF4F46E5)),
                onPressed: () => _openEvaluationDetailModal(it, isDark),
              ),
              if (canReview)
                TextButton(
                  onPressed: () => context.go('/student/exams/result/$examId'),
                  child: const Text('Exam Report',
                      style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _openEvaluationDetailModal(Map<String, dynamic> it, bool isDark) {
    final pct = (it['percentage'] as num? ?? 0).toDouble();
    final gCol = _pctColor(pct);
    final examId = it['exam_id']?.toString();
    final canReview = it['can_review_exam'] == true &&
        examId != null &&
        examId.isNotEmpty;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg(isDark),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          it['title']?.toString() ?? 'Evaluation Detail',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text(
                '${it['subject_name']} • ${it['type_label']} • ${it['formatted_date']}',
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: gCol.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: gCol.withValues(alpha: 0.25)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Final Score',
                            style: TextStyle(
                                fontSize: 11.5, color: _txtSecondary(isDark))),
                        Text(
                          '${it['obtained_marks']} / ${it['max_marks']}',
                          style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: _txtPrimary(isDark),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Percentage & Grade',
                            style: TextStyle(
                                fontSize: 11.5, color: _txtSecondary(isDark))),
                        Text(
                          '${pct.toStringAsFixed(1)}% (${it['grade']})',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: gCol,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _componentBadge('Theory', '${it['theory_marks'] ?? 0}', isDark),
                  _componentBadge(
                      'Practical', '${it['practical_marks'] ?? 0}', isDark),
                  _componentBadge(
                      'Internal', '${it['internal_marks'] ?? 0}', isDark),
                  _componentBadge('Grace', '${it['grace_marks'] ?? 0}', isDark),
                  if (it['class_rank'] != null)
                    _componentBadge(
                        'Class Rank', '#${it['class_rank']}', isDark),
                ],
              ),
              if ((it['remarks']?.toString() ?? '').isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('Faculty Remarks',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _txtSecondary(isDark))),
                const SizedBox(height: 4),
                Text(it['remarks'].toString(),
                    style: TextStyle(fontSize: 13, color: _txtPrimary(isDark))),
              ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close')),
          if (canReview)
            FilledButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                context.go('/student/exams/review/$examId');
              },
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF4F46E5)),
              icon: const Icon(Icons.rate_review_rounded, size: 16),
              label: const Text('Post-Exam Review'),
            ),
        ],
      ),
    );
  }

  Widget _componentBadge(String label, String val, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _canvasBg(isDark),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Text('$label: $val',
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _txtPrimary(isDark))),
    );
  }
}

class _ResultKpi {
  final String title;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ResultKpi({
    required this.title,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
    required this.onTap,
  });
}

class _ScoreRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color progressColor;

  const _ScoreRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.5;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - stroke) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    final progPaint = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      progPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScoreRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.progressColor != progressColor;
}
