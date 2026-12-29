import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/screens/library/widgets/dialogs/premium_date_range_dialog.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../constants/app_fonts.dart';
import '../../providers/permission_provider.dart';
import '../../utils/download_helper.dart';
import '../../utils/nav_helper.dart';
import '../../widgets/permission_gate.dart';
import 'services/exams_api_service.dart';
import 'services/question_bank_lookup_helper.dart';
import 'utils/exam_nav_helper.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
typedef TeacherExams = ExamsManagementScreen;

class ExamsManagementScreen extends ConsumerStatefulWidget {
  final bool isStudentMode;

  const ExamsManagementScreen({super.key, this.isStudentMode = false});

  @override
  ConsumerState<ExamsManagementScreen> createState() =>
      _ExamsManagementScreenState();
}

class _ExamsManagementScreenState extends ConsumerState<ExamsManagementScreen> {
  final ExamsApiService _apiService = ExamsApiService.instance;

  bool get _isStudent {
    if (widget.isStudentMode) return true;
    return getExamsBaseRoute(context).startsWith('/student');
  }

  List<String> _calendarDates = [];

  // Overview data
  bool _isLoadingOverview = true;
  Map<String, dynamic> _kpis = {
    'total_exams': 0,
    'total_exams_change': '0%',
    'total_students_appeared': 0,
    'total_students_appeared_change': '0%',
    'average_score': 0.0,
    'average_score_change': '0%',
    'pass_percentage': 0.0,
    'pass_percentage_change': '0%',
  };
  Map<String, dynamic> _tabCounts = {
    'all': 0,
    'upcoming': 0,
    'ongoing': 0,
    'completed': 0,
  };
  List<Map<String, dynamic>> _performanceChart = [];
  List<Map<String, dynamic>> _topPerformers = [];
  List<Map<String, dynamic>> _recentActivities = [];

  // Table & Filter state
  bool _isLoadingTable = true;
  List<Map<String, dynamic>> _exams = [];
  Set<String> _selectedExamIds = {};
  String _activeStatusTab = 'all'; // all, upcoming, ongoing, completed
  final TextEditingController _searchController = TextEditingController();
  String _selectedClass = 'All Classes';
  String _selectedType = 'All Types';
  String _selectedStatus = 'All Status';
  String _dateRangeText = 'All Dates';
  DateTime? _filterStartDate;
  DateTime? _filterEndDate;

  // Pagination & Sorting
  int _currentPage = 1;
  int _pageSize = 10;
  int _totalCount = 24;
  int _totalPages = 3;
  String? _sortBy;
  String _sortOrder = 'asc';

  // Lookups
  List<String> _classList = ['All Classes'];
  List<Map<String, dynamic>> _classesWithSections = [];
  List<String> _typeList = ['All Types'];
  List<String> _statusList = [
    'All Status',
    'Scheduled',
    'Ongoing',
    'Completed'
  ];
  List<QuestionBankLookupItem> _academicSessionLookups = [];
  List<QuestionBankLookupItem> _examCategoryLookups = [];
  List<QuestionBankLookupItem> _examModeLookups = [];
  List<Map<String, dynamic>> _termLookups = [];
  List<Map<String, dynamic>> _subjectOfferings = [];
  List<Map<String, dynamic>> _allSubjects = [];
  final Map<String, String> _categoryNameToTypeCode = {};

  // Calendar State
  DateTime _currentCalendarMonth = DateTime.now();
  Set<int> get _highlightedCalendarDays {
    final days = <int>{};
    for (final ev in _exams) {
      final dStr = (ev['exam_date'] ?? ev['date'])?.toString();
      if (dStr != null) {
        try {
          final dt = DateTime.parse(dStr.split('T')[0]);
          if (dt.year == _currentCalendarMonth.year &&
              dt.month == _currentCalendarMonth.month) {
            days.add(dt.day);
          }
        } catch (_) {}
      }
    }
    for (final dStr in _calendarDates) {
      try {
        final dt = DateTime.parse(dStr.split('T')[0]);
        if (dt.year == _currentCalendarMonth.year &&
            dt.month == _currentCalendarMonth.month) {
          days.add(dt.day);
        }
      } catch (_) {}
    }
    return days;
  }

  // Dynamic Theme Helpers
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _bgCol =>
      _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF1E293B) : Colors.white;
  Color get _innerCardBg =>
      _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
  Color get _cardBorder =>
      _isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
  Color get _textPrimary =>
      _isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get _inputBg =>
      _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);

  Timer? _timingTickTimer;
  Duration _serverClockOffset = Duration.zero;

  DateTime get _serverNow => DateTime.now().toUtc().add(_serverClockOffset);

  bool _isWithinTakeWindow(Map<String, dynamic> exam) {
    final gate = exam['timing_gate'];
    if (gate is! Map) return exam['can_take_exam'] == true;
    if (gate['is_submitted'] == true || gate['is_terminated'] == true) {
      return false;
    }
    final rawStatus = (exam['raw_status'] ?? '').toString().toLowerCase();
    if (rawStatus == 'completed' ||
        rawStatus == 'published' ||
        rawStatus == 'cancelled' ||
        rawStatus == 'draft') {
      return false;
    }
    if (gate['is_flexible_timing'] == true ||
        gate['has_invigilator_grant'] == true) {
      return true;
    }
    final endIso = gate['end_time_iso']?.toString();
    final endDt = endIso != null ? DateTime.tryParse(endIso)?.toUtc() : null;
    if (endDt != null && _serverNow.isAfter(endDt)) return false;

    final openIso = gate['take_opens_at_iso']?.toString();
    final openDt = openIso != null ? DateTime.tryParse(openIso)?.toUtc() : null;
    if (openDt != null) {
      return !_serverNow.isBefore(openDt);
    }
    return exam['can_take_exam'] == true;
  }

  String _formatCountdown(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final hrs = total ~/ 3600;
    final mins = (total % 3600) ~/ 60;
    final secs = total % 60;
    if (hrs > 0) return '${hrs}h ${mins}m';
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _loadLookups();
    _loadDashboardOverview();
    _loadExamsTable();
    if (widget.isStudentMode) {
      _timingTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timingTickTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLookups() async {
    if (widget.isStudentMode) {
      if (!mounted) return;
      setState(() {
        _typeList = [
          'All Types',
          'Unit Test',
          'Term Exam',
          'Pre Board',
          'Practical',
          'LMS Assessment',
          'Surprise Quiz',
          'Weekly Test',
        ];
        _statusList = ['All Status', 'Upcoming', 'Ongoing', 'Completed'];
      });
      return;
    }
    try {
      final helper = QuestionBankLookupHelper.instance;
      final results = await Future.wait([
        _apiService.getExamManagementLookups(),
        helper.getAcademicSessions(),
        helper.getExamCategories(),
        helper.getExamModes(),
        helper.getExamStatuses(),
        _apiService.getQuestionBankClasses(),
      ]);

      if (!mounted) return;

      final res = results[0] as Map<String, dynamic>;
      final sessions = results[1] as List<QuestionBankLookupItem>;
      final helperCats = results[2] as List<QuestionBankLookupItem>;
      final modes = results[3] as List<QuestionBankLookupItem>;
      final statuses = results[4] as List<QuestionBankLookupItem>;
      final qbClasses = results[5] as List<String>;

      // Unified Exam Categories from Results & Assessment config (excludes Work-Assignment-only categories)
      final rawUnifiedCats = (res['exam_categories'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final List<QuestionBankLookupItem> cats = [];
      final catCodeMap = <String, String>{};
      if (rawUnifiedCats.isNotEmpty) {
        for (final c in rawUnifiedCats) {
          final name = (c['name'] ?? c['code'] ?? '').toString().trim();
          final typeCode = (c['type_code'] ?? name).toString().trim();
          if (name.isNotEmpty) {
            cats.add(QuestionBankLookupItem(code: name, name: name));
            catCodeMap[name] = typeCode;
          }
        }
      } else {
        cats.addAll(helperCats);
      }

      final rawSessions = (res['academic_sessions'] as List? ?? [])
          .whereType<Map>()
          .map((e) {
            final label =
                (e['label'] ?? e['name'] ?? e['code'] ?? '').toString().trim();
            final code = (e['code'] ?? label).toString().trim();
            return QuestionBankLookupItem(
                code: code, name: label.isEmpty ? code : label);
          })
          .where((s) => s.code.isNotEmpty)
          .toList();

      final rawTerms = (res['terms'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final rawOfferings = (res['subject_offerings'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final rawSubjects = (res['subjects'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final rawClasses =
          (res['classes'] as List? ?? []).map((e) => e.toString()).toList();
      final rawClassesWithSections =
          (res['classes_with_sections'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();

      final combinedClasses = <String>{};
      combinedClasses.addAll(rawClasses);
      combinedClasses.addAll(qbClasses);
      if (combinedClasses.isEmpty) {
        combinedClasses.addAll([
          'Class 5',
          'Class 6',
          'Class 7',
          'Class 8',
          'Class 9',
          'Class 10',
          'Class 11',
          'Class 12'
        ]);
      }

      setState(() {
        _academicSessionLookups =
            rawSessions.isNotEmpty ? rawSessions : sessions;
        _examCategoryLookups = cats;
        _categoryNameToTypeCode
          ..clear()
          ..addAll(catCodeMap);
        _examModeLookups = modes;
        _termLookups = rawTerms;
        _subjectOfferings = rawOfferings;
        _allSubjects = rawSubjects;
        _classesWithSections = rawClassesWithSections;
        _classList = ['All Classes', ...combinedClasses];
        if (cats.isNotEmpty) {
          _typeList = ['All Types', ...cats.map((c) => c.name)];
        }
        if (statuses.isNotEmpty) {
          _statusList = ['All Status', ...statuses.map((s) => s.name)];
        }
      });
    } catch (_) {}
  }

  Future<void> _loadDashboardOverview() async {
    if (!mounted) return;
    setState(() => _isLoadingOverview = true);
    try {
      final data = await _apiService.getExamsDashboardOverview();
      if (mounted && data.isNotEmpty) {
        setState(() {
          if (data['kpis'] is Map) {
            _kpis = Map<String, dynamic>.from(data['kpis']);
          }
          if (data['tab_counts'] is Map) {
            _tabCounts = Map<String, dynamic>.from(data['tab_counts']);
          }
          if (data['performance_chart'] is List) {
            _performanceChart = (data['performance_chart'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
          if (data['top_performers'] is List) {
            _topPerformers = (data['top_performers'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
          if (data['recent_activities'] is List) {
            _recentActivities = (data['recent_activities'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
          }
          if (data['calendar_dates'] is List) {
            _calendarDates = (data['calendar_dates'] as List)
                .map((e) => e.toString())
                .toList();
          }
          _isLoadingOverview = false;
        });
      } else {
        if (mounted) setState(() => _isLoadingOverview = false);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingOverview = false);
    }
  }

  Future<void> _loadExamsTable() async {
    if (!mounted) return;
    setState(() => _isLoadingTable = true);
    try {
      final res = await _apiService.getExamsPaged(
        statusTab: _activeStatusTab,
        search: _searchController.text,
        className: _selectedClass,
        type: _selectedType,
        status: _selectedStatus,
        startDate: _filterStartDate?.toIso8601String().split('T')[0],
        endDate: _filterEndDate?.toIso8601String().split('T')[0],
        page: _currentPage,
        pageSize: _pageSize,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
      );

      if (mounted) {
        setState(() {
          _exams = (res['exams'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          for (final ex in _exams) {
            final tg = ex['timing_gate'];
            if (tg is Map && tg['server_now_iso'] != null) {
              final srv =
                  DateTime.tryParse(tg['server_now_iso'].toString())?.toUtc();
              if (srv != null) {
                _serverClockOffset = srv.difference(DateTime.now().toUtc());
                break;
              }
            }
          }
          _totalCount = res['total_count'] ?? _exams.length;
          _totalPages = res['total_pages'] ?? 1;
          if (res['tab_counts'] is Map &&
              (res['tab_counts'] as Map).isNotEmpty) {
            _tabCounts = Map<String, dynamic>.from(res['tab_counts']);
          }
          _selectedExamIds.clear();
          _isLoadingTable = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingTable = false);
    }
  }

  void _onStatusTabSelected(String tabKey) {
    if (_activeStatusTab == tabKey) return;
    setState(() {
      _activeStatusTab = tabKey;
      _currentPage = 1;
    });
    _loadExamsTable();
  }

  void _applyFilters() {
    setState(() => _currentPage = 1);
    _loadExamsTable();
  }

  void _resetFilters() {
    setState(() {
      _searchController.clear();
      _selectedClass = 'All Classes';
      _selectedType = 'All Types';
      _selectedStatus = 'All Status';
      _activeStatusTab = 'all';
      _filterStartDate = null;
      _filterEndDate = null;
      _dateRangeText = 'All Dates';
      _currentPage = 1;
    });
    _loadExamsTable();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 1150;

    return Scaffold(
      backgroundColor: _bgCol,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTopHeader(context),
              const SizedBox(height: 20),
              _buildKpiCardsRow(),
              const SizedBox(height: 24),
              if (isDesktop) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 72,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildStatusTabsHeader(),
                          const SizedBox(height: 14),
                          _buildFilterToolbar(),
                          if (!_isStudent && _selectedExamIds.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _buildBulkActionsBar(),
                          ],
                          const SizedBox(height: 14),
                          _buildExamsTableCard(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 28,
                      child: Column(
                        children: [
                          _buildExamCalendarCard(),
                          const SizedBox(height: 20),
                          _buildQuickActionsCard(),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!_isStudent) ...[
                  const SizedBox(height: 24),
                  _buildBottomAnalyticsRow(),
                ],
              ] else ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildStatusTabsHeader(),
                    const SizedBox(height: 14),
                    _buildFilterToolbar(),
                    if (!_isStudent && _selectedExamIds.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _buildBulkActionsBar(),
                    ],
                    const SizedBox(height: 14),
                    _buildExamsTableCard(),
                    const SizedBox(height: 20),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth >= 600) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _buildExamCalendarCard()),
                              const SizedBox(width: 16),
                              Expanded(child: _buildQuickActionsCard()),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            _buildExamCalendarCard(),
                            const SizedBox(height: 16),
                            _buildQuickActionsCard(),
                          ],
                        );
                      },
                    ),
                    if (!_isStudent) ...[
                      const SizedBox(height: 20),
                      _buildBottomAnalyticsRow(),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================================
  // 1. TOP HEADER & NAVIGATION
  // ============================================================================

  Widget _buildTopHeader(BuildContext context) {
    final shellBar = hasShellTopBar(context);
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 12,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!shellBar) ...[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.3)),
                    ),
                    child: const Icon(Icons.event_note_rounded,
                        color: Color(0xFF3B82F6), size: 24),
                  ),
                  const SizedBox(width: 14),
                ],
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!shellBar) ...[
                        Text(
                          _isStudent ? 'My Examinations' : 'Examinations',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary,
                            fontFamily: AppFonts.heading,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        _isStudent
                            ? 'View your scheduled & published exams, take assessments, and check results'
                            : 'Manage exams, create results and analyze performance',
                        style: TextStyle(
                          fontSize: 13,
                          color: _textSecondary,
                          fontFamily: AppFonts.body,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_isStudent)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    _loadDashboardOverview();
                    _loadExamsTable();
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('Refresh',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _cardBorder),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: () => context.go('/student/results'),
                  icon: const Icon(Icons.emoji_events_rounded,
                      size: 17, color: Colors.white),
                  label: const Text(
                    'Report Cards',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            )
          else
            PermissionGate(
              permissionKey: 'exam_system.screen.list.create',
              anyOf: const [
                'exam_system.screen.create_edit.create',
                'academic_teacher_portal.screen.exams.create',
              ],
              child: ElevatedButton.icon(
                onPressed: () => _openCreateExamDialog(context),
                icon:
                    const Icon(Icons.add_rounded, size: 18, color: Colors.white),
                label: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Create Examination',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white),
                    ),
                    SizedBox(width: 4),
                    Icon(Icons.arrow_drop_down_rounded,
                        size: 18, color: Colors.white),
                  ],
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================================
  // 2. KPI CARDS ROW (4 CARDS)
  // ============================================================================

  Widget _buildKpiCardsRow() {
    if (_isLoadingOverview) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LinearProgressIndicator(),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - 36) / 4;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _buildKpiCard(
              title: _isStudent ? 'Assigned Exams' : 'Total Exams',
              value: '${_kpis['total_exams'] ?? (_isStudent ? 0 : 24)}',
              badge: _kpis['total_exams_change'] ??
                  (_isStudent ? 'Scheduled' : '↑ 8%'),
              icon: Icons.calendar_today_rounded,
              iconColor: Theme.of(context).colorScheme.primary,
              iconBgColor: const Color(0xFFEFF6FF),
              width: cardWidth > 200 ? cardWidth : constraints.maxWidth / 2 - 8,
            ),
            _buildKpiCard(
              title: _isStudent ? 'Exams Attempted' : 'Total Students Appeared',
              value:
                  '${_kpis['total_students_appeared'] ?? (_isStudent ? 0 : 1248)}',
              badge: _kpis['total_students_appeared_change'] ??
                  (_isStudent ? 'Submitted' : '↑ 5%'),
              icon: _isStudent
                  ? Icons.assignment_turned_in_rounded
                  : Icons.groups_rounded,
              iconColor: const Color(0xFF16A34A),
              iconBgColor: const Color(0xFFF0FDF4),
              width: cardWidth > 200 ? cardWidth : constraints.maxWidth / 2 - 8,
            ),
            _buildKpiCard(
              title: _isStudent ? 'My Average Score' : 'Average Score',
              value: '${_kpis['average_score'] ?? (_isStudent ? 0.0 : 78.5)}%',
              badge: _kpis['average_score_change'] ??
                  (_isStudent ? 'Published' : '↑ 2%'),
              icon: Icons.emoji_events_rounded,
              iconColor: const Color(0xFF9333EA),
              iconBgColor: const Color(0xFFFAF5FF),
              width: cardWidth > 200 ? cardWidth : constraints.maxWidth / 2 - 8,
            ),
            _buildKpiCard(
              title: 'Pass Percentage',
              value:
                  '${_kpis['pass_percentage'] ?? (_isStudent ? 0.0 : 96.2)}%',
              badge: _kpis['pass_percentage_change'] ??
                  (_isStudent ? 'Qualified' : '↑ 1%'),
              icon: Icons.bar_chart_rounded,
              iconColor: const Color(0xFFEA580C),
              iconBgColor: const Color(0xFFFFF7ED),
              width: cardWidth > 200 ? cardWidth : constraints.maxWidth / 2 - 8,
            ),
          ],
        );
      },
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String badge,
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required double width,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: const [
          BoxShadow(
              color: Color(0x06000000), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _isDark ? iconColor.withValues(alpha: 0.18) : iconBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: _textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _isDark
                            ? const Color(0xFF064E3B).withValues(alpha: 0.3)
                            : const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        badge,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: _isDark
                              ? const Color(0xFF4ADE80)
                              : const Color(0xFF16A34A),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================================
  // 3. HORIZONTAL STATUS TABS (ALL, UPCOMING, ONGOING, COMPLETED)
  // ============================================================================

  Widget _buildStatusTabsHeader() {
    final allCount = _tabCounts['all'] ?? _exams.length;
    final upcomingCount = _tabCounts['upcoming'] ?? 0;
    final ongoingCount = _tabCounts['ongoing'] ?? 0;
    final completedCount = _tabCounts['completed'] ?? 0;
    final perm = ref.watch(permissionProvider);
    final enforceTabRbac = !_isStudent && perm.isLoaded;
    final visibleKeys = <String>[
      if (!enforceTabRbac || perm.canViewTab('exam_system.screen.list.tab.all.view'))
        'all',
      if (!enforceTabRbac ||
          perm.canViewTab('exam_system.screen.list.tab.upcoming.view'))
        'upcoming',
      if (!enforceTabRbac ||
          perm.canViewTab('exam_system.screen.list.tab.ongoing.view'))
        'ongoing',
      if (!enforceTabRbac ||
          perm.canViewTab('exam_system.screen.list.tab.completed.view'))
        'completed',
    ];
    if (visibleKeys.isNotEmpty && !visibleKeys.contains(_activeStatusTab)) {
      final fallback = visibleKeys.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeStatusTab != fallback) {
          _onStatusTabSelected(fallback);
        }
      });
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _cardBorder)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (visibleKeys.contains('all')) ...[
              _buildStatusTabItem(title: 'All Exams ($allCount)', key: 'all'),
              const SizedBox(width: 8),
            ],
            if (visibleKeys.contains('upcoming')) ...[
              _buildStatusTabItem(
                  title: 'Upcoming ($upcomingCount)', key: 'upcoming'),
              const SizedBox(width: 8),
            ],
            if (visibleKeys.contains('ongoing')) ...[
              _buildStatusTabItem(
                  title: 'Ongoing ($ongoingCount)', key: 'ongoing'),
              const SizedBox(width: 8),
            ],
            if (visibleKeys.contains('completed'))
              _buildStatusTabItem(
                  title: 'Completed ($completedCount)', key: 'completed'),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusTabItem({required String title, required String key}) {
    final isActive = _activeStatusTab == key;
    return InkWell(
      onTap: () => _onStatusTabSelected(key),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 2.5,
            ),
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            color: isActive ? const Color(0xFF3B82F6) : _textSecondary,
          ),
        ),
      ),
    );
  }

  // ============================================================================
  // 4. FILTER TOOLBAR & BULK ACTIONS
  // ============================================================================

  Widget _buildFilterToolbar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 1140;

        if (isWide) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _cardBorder),
            ),
            child: Row(
              children: [
                // Search Field expanding smoothly
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchController,
                      onSubmitted: (_) => _applyFilters(),
                      style: TextStyle(fontSize: 13, color: _textPrimary),
                      decoration: InputDecoration(
                        hintText: 'Search exams...',
                        hintStyle:
                            TextStyle(color: _textSecondary, fontSize: 13),
                        prefixIcon: Icon(Icons.search_rounded,
                            size: 18, color: _textSecondary),
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 0, horizontal: 10),
                        filled: true,
                        fillColor: _inputBg,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _cardBorder)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _cardBorder)),
                        focusedBorder: OutlineInputBorder(
                            borderRadius:
                                const BorderRadius.all(Radius.circular(8)),
                            borderSide: BorderSide(
                                color: Theme.of(context).colorScheme.primary)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // Class Dropdown (Admin/Teacher only)
                if (!_isStudent) ...[
                  _buildFilterDropdown(
                    value: _selectedClass,
                    items: _classList,
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedClass = val);
                        _applyFilters();
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                ],

                // Type Dropdown
                _buildFilterDropdown(
                  value: _selectedType,
                  items: _typeList,
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedType = val);
                      _applyFilters();
                    }
                  },
                ),
                const SizedBox(width: 8),

                // Status Dropdown
                _buildFilterDropdown(
                  value: _selectedStatus,
                  items: _statusList,
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedStatus = val);
                      _applyFilters();
                    }
                  },
                ),
                const SizedBox(width: 8),

                // Date Range Button
                _buildDateRangeButton(),
                const SizedBox(width: 8),

                // Blue Filter Button
                ElevatedButton.icon(
                  onPressed: _applyFilters,
                  icon: const Icon(Icons.filter_list_rounded,
                      size: 16, color: Colors.white),
                  label: const Text('Filter',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(width: 6),

                // Reset Button
                TextButton(
                  onPressed: _resetFilters,
                  child: Text('Reset',
                      style: TextStyle(
                          fontSize: 13,
                          color: _textSecondary,
                          fontWeight: FontWeight.w500)),
                ),
              ],
            ),
          );
        }

        // Medium or Mobile (Adaptive Responsive Layout)
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: TextField(
                        controller: _searchController,
                        onSubmitted: (_) => _applyFilters(),
                        style: TextStyle(fontSize: 13, color: _textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search exams...',
                          hintStyle:
                              TextStyle(color: _textSecondary, fontSize: 13),
                          prefixIcon: Icon(Icons.search_rounded,
                              size: 18, color: _textSecondary),
                          contentPadding: const EdgeInsets.symmetric(
                              vertical: 0, horizontal: 10),
                          filled: true,
                          fillColor: _inputBg,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: _cardBorder)),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: _cardBorder)),
                          focusedBorder: OutlineInputBorder(
                              borderRadius:
                                  const BorderRadius.all(Radius.circular(8)),
                              borderSide: BorderSide(
                                  color:
                                      Theme.of(context).colorScheme.primary)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _applyFilters,
                    icon: const Icon(Icons.filter_list_rounded,
                        size: 16, color: Colors.white),
                    label: const Text('Filter',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: _resetFilters,
                    child: Text('Reset',
                        style: TextStyle(
                            fontSize: 13,
                            color: _textSecondary,
                            fontWeight: FontWeight.w500)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (!_isStudent)
                    _buildFilterDropdown(
                      value: _selectedClass,
                      items: _classList,
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedClass = val);
                          _applyFilters();
                        }
                      },
                    ),
                  _buildFilterDropdown(
                    value: _selectedType,
                    items: _typeList,
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedType = val);
                        _applyFilters();
                      }
                    },
                  ),
                  _buildFilterDropdown(
                    value: _selectedStatus,
                    items: _statusList,
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedStatus = val);
                        _applyFilters();
                      }
                    },
                  ),
                  _buildDateRangeButton(),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDateRangeButton() {
    return InkWell(
      onTap: _pickDateRange,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: _inputBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _cardBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.calendar_month_outlined,
                size: 16, color: _textSecondary),
            const SizedBox(width: 6),
            Text(_dateRangeText,
                style: TextStyle(
                    fontSize: 12,
                    color: _textPrimary,
                    fontWeight: FontWeight.w500)),
            const SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down_rounded,
                size: 16, color: _textSecondary),
          ],
        ),
      ),
    );
  }

  /// Bulk Actions Toolbar when checkboxes are selected
  Widget _buildBulkActionsBar() {
    final count = _selectedExamIds.length;
    final isAllSelected =
        _selectedExamIds.length == _exams.length && _exams.isNotEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: _isDark ? const Color(0xFF1E293B) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _isDark
              ? const Color(0xFF3B82F6).withValues(alpha: 0.5)
              : const Color(0xFF93C5FD),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.check_circle_rounded,
                    size: 16, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(width: 8),
              Text(
                '$count examination${count > 1 ? 's' : ''} selected',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _isDark ? Colors.white : const Color(0xFF1E3A8A),
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () {
                  setState(() {
                    if (isAllSelected) {
                      _selectedExamIds.clear();
                    } else {
                      _selectedExamIds =
                          _exams.map((e) => e['id'].toString()).toSet();
                    }
                  });
                },
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  isAllSelected
                      ? 'Deselect All'
                      : 'Select All (${_exams.length})',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary),
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Bulk Publish
              PermissionGate(
                permissionKey: 'exam_system.feature.publish_scores',
                anyOf: const [
                  'exam_system.screen.list.update',
                  'academic_teacher_portal.screen.exams.update',
                ],
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ElevatedButton.icon(
                    onPressed: _bulkPublishResults,
                    icon: const Icon(Icons.verified_rounded,
                        size: 15, color: Colors.white),
                    label: const Text('Publish Results',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                    ),
                  ),
                ),
              ),

              // Bulk Status Update
              PermissionGate(
                permissionKey: 'exam_system.screen.list.update',
                anyOf: const ['academic_teacher_portal.screen.exams.update'],
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: OutlinedButton.icon(
                    onPressed: _showBulkStatusDialog,
                    icon: Icon(Icons.sync_rounded,
                        size: 15,
                        color:
                            _isDark ? Colors.white : const Color(0xFF0F172A)),
                    label: Text('Change Status',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _isDark
                                ? Colors.white
                                : const Color(0xFF0F172A))),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: _cardBorder),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                    ),
                  ),
                ),
              ),

              // Bulk Export / Hall Tickets
              OutlinedButton.icon(
                onPressed: _bulkExportHallTickets,
                icon: Icon(Icons.download_rounded,
                    size: 15,
                    color: _isDark ? Colors.white : const Color(0xFF0F172A)),
                label: Text('Export Schedules',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color:
                            _isDark ? Colors.white : const Color(0xFF0F172A))),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: _cardBorder),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
              ),
              const SizedBox(width: 8),

              // Bulk Delete
              PermissionGate(
                permissionKey: 'exam_system.screen.list.delete',
                anyOf: const ['academic_teacher_portal.screen.exams.delete'],
                child: ElevatedButton.icon(
                  onPressed: _bulkDeleteExams,
                  icon: const Icon(Icons.delete_outline_rounded,
                      size: 15, color: Colors.white),
                  label: const Text('Delete',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    elevation: 0,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
              const SizedBox(width: 4),

              // Dismiss / Deselect
              IconButton(
                icon:
                    Icon(Icons.close_rounded, size: 18, color: _textSecondary),
                tooltip: 'Clear Selection',
                onPressed: () => setState(() => _selectedExamIds.clear()),
                splashRadius: 16,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _bulkPublishResults() async {
    final count = _selectedExamIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Bulk Publish Results',
            style: TextStyle(fontWeight: FontWeight.w700, color: _textPrimary)),
        content: Text(
            'Are you sure you want to publish results for $count selected examination(s)? This will notify students and guardians.',
            style: TextStyle(fontSize: 13, color: _textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: _textSecondary))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm & Publish',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final res = await _apiService.bulkPublishExams(_selectedExamIds.toList());
      final publishedCount = res['updated_count'] ?? count;
      setState(() {
        _selectedExamIds.clear();
      });
      _loadDashboardOverview();
      _loadExamsTable();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Results successfully published for $publishedCount examination(s)!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk publish failed: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _showBulkStatusDialog() async {
    final count = _selectedExamIds.length;
    String targetStatus = 'Scheduled';

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          backgroundColor: _cardBg,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text('Change Status ($count Exams)',
              style:
                  TextStyle(fontWeight: FontWeight.w700, color: _textPrimary)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'Select the new status to apply to all $count selected examinations:',
                  style: TextStyle(fontSize: 13, color: _textSecondary)),
              const SizedBox(height: 14),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                initialValue: targetStatus,
                dropdownColor: _cardBg,
                style: TextStyle(color: _textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Target Status',
                  labelStyle: TextStyle(color: _textSecondary),
                  filled: true,
                  fillColor: _inputBg,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: _cardBorder)),
                ),
                items: const [
                  DropdownMenuItem(
                      value: 'Scheduled', child: Text('Scheduled')),
                  DropdownMenuItem(value: 'Ongoing', child: Text('Ongoing')),
                  DropdownMenuItem(
                      value: 'Completed', child: Text('Completed')),
                  DropdownMenuItem(
                      value: 'Cancelled', child: Text('Cancelled')),
                ],
                onChanged: (v) {
                  if (v != null) setDlgState(() => targetStatus = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('Cancel', style: TextStyle(color: _textSecondary))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary),
              onPressed: () => Navigator.of(ctx).pop(targetStatus),
              child: const Text('Apply Status',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    if (result == null || !mounted) return;

    try {
      final res = await _apiService.bulkUpdateExamStatus(
          _selectedExamIds.toList(), result);
      final updatedCount = res['updated_count'] ?? count;
      setState(() {
        _selectedExamIds.clear();
      });
      _loadDashboardOverview();
      _loadExamsTable();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Updated status to "$result" for $updatedCount examination(s)!'),
            backgroundColor: Theme.of(context).colorScheme.primary,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk status update failed: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _bulkExportHallTickets() async {
    final count = _selectedExamIds.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'Generating schedule export bundle for $count examination(s)...'),
        backgroundColor: Theme.of(context).colorScheme.primary,
        duration: const Duration(seconds: 2),
      ),
    );
    try {
      final csvBytes =
          await _apiService.bulkExportSchedules(_selectedExamIds.toList());
      final filename =
          'exam_schedules_export_${DateTime.now().millisecondsSinceEpoch}.csv';
      await getDownloadHelper().downloadBytes(csvBytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exam schedules exported successfully ($filename)!'),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Schedule export failed: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _bulkDeleteExams() async {
    final count = _selectedExamIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626)),
            const SizedBox(width: 8),
            Text('Confirm Deletion',
                style: TextStyle(
                    fontWeight: FontWeight.w700, color: _textPrimary)),
          ],
        ),
        content: Text(
            'Are you sure you want to permanently delete $count selected examination(s)? This action cannot be undone.',
            style: TextStyle(fontSize: 13, color: _textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: _textSecondary))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete Permanently',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    for (final id in _selectedExamIds) {
      try {
        await _apiService.deleteExam(id);
      } catch (_) {}
    }

    setState(() {
      _exams.removeWhere((e) => _selectedExamIds.contains(e['id']?.toString()));
      _selectedExamIds.clear();
    });
    _loadDashboardOverview();
    _loadExamsTable();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Successfully removed $count examination(s).'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  Widget _buildFilterDropdown({
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    final validVal = items.contains(value) ? value : items.first;
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _cardBorder),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: validVal,
          dropdownColor: _cardBg,
          icon: Icon(Icons.keyboard_arrow_down_rounded,
              size: 18, color: _textSecondary),
          style: TextStyle(
              fontSize: 12.5, color: _textPrimary, fontWeight: FontWeight.w500),
          items: items
              .map((it) => DropdownMenuItem(
                  value: it,
                  child: Text(it, style: TextStyle(color: _textPrimary))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final res = await PremiumDateRangeDialog.show(
      context,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 2),
      initialDateRange: DateTimeRange(
        start: _filterStartDate ?? DateTime(now.year, now.month, 1),
        end: _filterEndDate ?? DateTime(now.year, now.month + 1, 0),
      ),
      title: 'Filter Exams by Date Range',
    );
    if (res == null) return;
    if (res.isCleared) {
      setState(() {
        _filterStartDate = null;
        _filterEndDate = null;
        _dateRangeText = 'Date Range';
        _currentPage = 1;
      });
      _applyFilters();
      return;
    }
    final picked = res.toDateTimeRange();
    if (picked != null) {
      setState(() {
        _filterStartDate = picked.start;
        _filterEndDate = picked.end;
        _dateRangeText =
            '${picked.start.day} ${_monthName(picked.start.month)} ${picked.start.year} - ${picked.end.day} ${_monthName(picked.end.month)} ${picked.end.year}';
      });
      _applyFilters();
    }
  }

  String _monthName(int m) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return months[m - 1];
  }

  // ============================================================================
  // 5. EXAMS DATA TABLE & PAGINATION
  // ============================================================================

  Widget _buildExamsTableCard() {
    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: const [
          BoxShadow(
              color: Color(0x06000000), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        children: [
          if (_isLoadingTable && _exams.isNotEmpty)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
            ),
          // Table Content
          if (_isLoadingTable && _exams.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                  child: CircularProgressIndicator(
                      color: Theme.of(context).colorScheme.primary)),
            )
          else if (_exams.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.event_busy_rounded,
                        size: 48, color: _textSecondary),
                    const SizedBox(height: 12),
                    Text('No examinations found',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary)),
                    const SizedBox(height: 4),
                    Text(
                        _isStudent
                            ? 'No published or scheduled exams are assigned to your class/section right now.'
                            : 'Try adjusting your search criteria or create a new examination.',
                        style: TextStyle(fontSize: 13, color: _textSecondary)),
                    if (!_isStudent) ...[
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () => _openCreateExamDialog(context),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Create Examination'),
                        style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white),
                      ),
                    ],
                  ],
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final spacing = constraints.maxWidth > 1050
                    ? ((constraints.maxWidth - 780) / 8.0).clamp(10.0, 20.0)
                    : 12.0;

                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: ResizableDataTable(
                      showCheckboxColumn: !_isStudent,
                      dataRowMinHeight: 54,
                      dataRowMaxHeight: 72,
                      horizontalMargin: 12,
                      columnSpacing: spacing,
                      onSelectAll: _isStudent
                          ? null
                          : (val) {
                              setState(() {
                                if (val == true) {
                                  for (final ex in _exams) {
                                    final id = ex['id']?.toString();
                                    if (id != null && id.isNotEmpty) {
                                      _selectedExamIds.add(id);
                                    }
                                  }
                                } else {
                                  _selectedExamIds.clear();
                                }
                              });
                            },
                      headingRowColor: WidgetStateProperty.all(_innerCardBg),
                      headingTextStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _textSecondary,
                        letterSpacing: 0.3,
                      ),
                      dataRowColor: WidgetStateProperty.resolveWith<Color?>(
                          (Set<WidgetState> states) {
                        if (states.contains(WidgetState.selected)) {
                          return Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: _isDark ? 0.2 : 0.08);
                        }
                        return _cardBg;
                      }),
                      sortColumnIndex: const [
                        null,
                        'title',
                        'class',
                        'subject',
                        'type',
                        'date',
                        'time',
                        'status',
                        null
                      ].contains(_sortBy)
                          ? const [
                              null,
                              'title',
                              'class',
                              'subject',
                              'type',
                              'date',
                              'time',
                              'status',
                              null
                            ].indexOf(_sortBy)
                          : null,
                      sortAscending: _sortOrder == 'asc',
                      columns: [
                        const DataColumn(label: Text('#')),
                        DataColumn(
                          label: const Text('Exam Name'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'title';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Class'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'class';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Subject'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'subject';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Type'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'type';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Date'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'date';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Time'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'time';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        DataColumn(
                          label: const Text('Status'),
                          onSort: (_, asc) {
                            setState(() {
                              _sortBy = 'status';
                              _sortOrder = asc ? 'asc' : 'desc';
                              _currentPage = 1;
                            });
                            _loadExamsTable();
                          },
                        ),
                        const DataColumn(label: Text('Actions')),
                      ],
                      rows: List.generate(_exams.length, (index) {
                        final ex = _exams[index];
                        final id = ex['id']?.toString() ?? '';
                        final isSelected = _selectedExamIds.contains(id);
                        final serialNum =
                            (_currentPage - 1) * _pageSize + index + 1;
                        final secText = (ex['section'] ?? '').toString().trim();
                        final classDisplay = (secText.isNotEmpty &&
                                secText != 'All')
                            ? '${ex['class'] ?? 'All Classes'} • Sec $secText'
                            : (ex['class'] ?? 'All Classes').toString();
                        final subjectDisplay =
                            (ex['subject_name'] ?? ex['subject'] ?? 'General')
                                .toString();
                        final isXpOnly = ex['counts_toward_result'] == false;
                        final xpReward =
                            int.tryParse('${ex['xp_reward'] ?? 0}') ?? 0;
                        final termCode =
                            (ex['term_code'] ?? '').toString().trim();

                        return DataRow(
                          selected: !_isStudent && isSelected,
                          onSelectChanged: _isStudent
                              ? null
                              : (val) {
                                  setState(() {
                                    if (val == true) {
                                      _selectedExamIds.add(id);
                                    } else {
                                      _selectedExamIds.remove(id);
                                    }
                                  });
                                },
                          cells: [
                            DataCell(Text('$serialNum',
                                style: TextStyle(
                                    fontSize: 12.5, color: _textSecondary))),
                            DataCell(
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 230),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ex['title'] ?? 'Institutional Exam',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: _textPrimary,
                                      ),
                                    ),
                                    if (isXpOnly || termCode.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 2,
                                          children: [
                                            if (isXpOnly)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFF7C3AED)
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  border: Border.all(
                                                      color: const Color(
                                                              0xFF7C3AED)
                                                          .withValues(
                                                              alpha: 0.4)),
                                                ),
                                                child: Text(
                                                  '+${xpReward > 0 ? xpReward : 50} XP • Practice',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w600,
                                                    color: _isDark
                                                        ? const Color(
                                                            0xFFC4B5FD)
                                                        : const Color(
                                                            0xFF6D28D9),
                                                  ),
                                                ),
                                              ),
                                            if (termCode.isNotEmpty)
                                              Text(
                                                termCode,
                                                style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: _textSecondary),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 110),
                                child: Text(
                                  classDisplay,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12, color: _textSecondary),
                                ),
                              ),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 110),
                                child: Text(
                                  subjectDisplay,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: _textPrimary),
                                ),
                              ),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 110),
                                child: Text(
                                  ex['type'] ?? 'Exam',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12, color: _textSecondary),
                                ),
                              ),
                            ),
                            DataCell(Text(ex['date'] ?? '-',
                                style: TextStyle(
                                    fontSize: 12, color: _textSecondary))),
                            DataCell(Text(ex['time'] ?? 'Flexible',
                                style: TextStyle(
                                    fontSize: 12, color: _textSecondary))),
                            DataCell(
                                _buildStatusBadge(ex['status'] ?? 'Scheduled')),
                            DataCell(_buildRowActions(ex)),
                          ],
                        );
                      }),
                    ),
                  ),
                );
              },
            ),
          // Pagination Bar
          Divider(height: 1, color: _cardBorder),
          _buildPaginationBar(),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    final s = status.toLowerCase().trim();
    Color base;
    Color lightTxt;
    if (s == 'scheduled') {
      base = const Color(0xFF10B981);
      lightTxt = const Color(0xFF15803D);
    } else if (s == 'access granted') {
      base = const Color(0xFF7C3AED);
      lightTxt = const Color(0xFF6D28D9);
    } else if (s == 'pre-start open') {
      base = const Color(0xFF2563EB);
      lightTxt = const Color(0xFF1D4ED8);
    } else if (s == 'ongoing' || s == 'in progress') {
      base = const Color(0xFFF59E0B);
      lightTxt = const Color(0xFFB45309);
    } else if (s == 'result published') {
      base = const Color(0xFF16A34A);
      lightTxt = const Color(0xFF15803D);
    } else if (s == 'submitted') {
      base = const Color(0xFF6366F1);
      lightTxt = const Color(0xFF4338CA);
    } else if (s == 'completed') {
      base = const Color(0xFF0EA5E9);
      lightTxt = const Color(0xFF0369A1);
    } else if (s == 'cancelled') {
      base = const Color(0xFFEF4444);
      lightTxt = const Color(0xFFDC2626);
    } else {
      base = const Color(0xFF64748B);
      lightTxt = const Color(0xFF475569);
    }

    final bg =
        _isDark ? base.withValues(alpha: 0.18) : base.withValues(alpha: 0.12);
    final txt = _isDark ? Color.lerp(base, Colors.white, 0.35)! : lightTxt;
    final brd =
        _isDark ? base.withValues(alpha: 0.42) : base.withValues(alpha: 0.28);

    return Container(
      constraints: const BoxConstraints(minWidth: 82),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: brd),
      ),
      child: Center(
        child: Text(
          status,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: txt,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  Widget _buildRowActions(Map<String, dynamic> exam) {
    if (_isStudent) {
      final examId = exam['id']?.toString() ?? '';
      final canTake = _isWithinTakeWindow(exam);
      final canViewResult = exam['can_view_result'] == true;
      final canReview = exam['can_review'] == true;
      final inProgress =
          (exam['session_status']?.toString().toLowerCase() ?? '') == 'active';
      final isSubmitted = exam['is_submitted'] == true;
      final score = exam['obtained_score'];
      final totalMarks = exam['total_marks'];
      final tg = exam['timing_gate'] is Map ? exam['timing_gate'] as Map : null;
      final openIso = tg?['take_opens_at_iso']?.toString();
      final openDt =
          openIso != null ? DateTime.tryParse(openIso)?.toUtc() : null;
      final isExamOver = exam['is_exam_over'] == true;
      final opensIn = (!canTake &&
              !isSubmitted &&
              !isExamOver &&
              openDt != null &&
              _serverNow.isBefore(openDt))
          ? openDt.difference(_serverNow)
          : null;

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canTake)
            ElevatedButton.icon(
              onPressed: () {
                final base = getExamsBaseRoute(context);
                context.go('$base/instructions?examId=$examId');
              },
              icon: Icon(
                  inProgress ? Icons.play_arrow_rounded : Icons.edit_document,
                  size: 15,
                  color: Colors.white),
              label: Text(
                inProgress ? 'Resume Exam' : 'Take Exam',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: const Size(0, 32),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            )
          else if (canViewResult || canReview)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canViewResult && score != null)
                  Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$score / ${totalMarks ?? ''}',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF15803D)),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () {
                    if (canReview) {
                      final base = getExamsBaseRoute(context);
                      context.go('$base/review/$examId');
                    } else {
                      _showStudentExamDetailsDialog(exam);
                    }
                  },
                  icon: const Icon(Icons.fact_check_rounded, size: 15),
                  label: Text(
                      canReview ? 'View Result & Review' : 'View Result',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF7C3AED),
                    side: BorderSide(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.45)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    minimumSize: const Size(0, 32),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (opensIn != null)
                  Tooltip(
                    message:
                        'Take Exam opens 15 minutes before the scheduled start time',
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: const Color(0xFFF59E0B)
                                .withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        'Opens in ${_formatCountdown(opensIn)}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB45309)),
                      ),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _showStudentExamDetailsDialog(exam),
                  icon: Icon(
                    isSubmitted
                        ? Icons.hourglass_bottom_rounded
                        : Icons.info_outline_rounded,
                    size: 15,
                  ),
                  label: Text(
                    isSubmitted ? 'Awaiting Result' : 'View Details',
                    style: const TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _textSecondary,
                    side: BorderSide(color: _cardBorder),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    minimumSize: const Size(0, 32),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Edit Exam
        IconButton(
          icon: const Icon(Icons.edit_outlined,
              size: 18, color: Color(0xFF64748B)),
          tooltip: 'Edit Examination',
          splashRadius: 18,
          onPressed: () => _openEditExamDialog(exam),
        ),
        // More context menu
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded,
              size: 18, color: Color(0xFF64748B)),
          tooltip: 'More Actions',
          splashRadius: 18,
          onSelected: (action) => _handleExamAction(action, exam),
          itemBuilder: (context) {
            final base = getExamsBaseRoute(context);
            final canMonitor = !base.startsWith('/student');
            return [
              PopupMenuItem(
                value: 'take_exam',
                child: Row(
                  children: [
                    Icon(Icons.play_circle_fill_rounded,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text('Take Exam',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.primary)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'review',
                child: Row(
                  children: [
                    Icon(Icons.fact_check_rounded,
                        size: 16, color: Color(0xFF7C3AED)),
                    SizedBox(width: 8),
                    Text('Review',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF7C3AED))),
                  ],
                ),
              ),
              if (canMonitor)
                const PopupMenuItem(
                  value: 'live_monitoring',
                  child: Row(
                    children: [
                      Icon(Icons.monitor_heart_rounded,
                          size: 16, color: Color(0xFF0D9488)),
                      SizedBox(width: 8),
                      Text('Live Exam Monitoring',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0D9488))),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: 'build_paper',
                child: Row(
                  children: [
                    Icon(Icons.build_rounded,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    const Text('Build / Edit Paper',
                        style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'marks_entry',
                child: Row(
                  children: [
                    Icon(Icons.fact_check_outlined,
                        size: 16, color: Color(0xFF16A34A)),
                    SizedBox(width: 8),
                    Text('Marks Entry', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'view_results',
                child: Row(
                  children: [
                    Icon(Icons.emoji_events_outlined,
                        size: 16, color: Color(0xFFEA580C)),
                    SizedBox(width: 8),
                    Text('Results & Ranking', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'download_pdf',
                child: Row(
                  children: [
                    Icon(Icons.picture_as_pdf_outlined,
                        size: 16, color: Color(0xFF9333EA)),
                    SizedBox(width: 8),
                    Text('Download Question Paper',
                        style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline_rounded,
                        size: 16, color: Colors.red),
                    SizedBox(width: 8),
                    Text('Delete Examination',
                        style: TextStyle(fontSize: 13, color: Colors.red)),
                  ],
                ),
              ),
            ];
          },
        ),
      ],
    );
  }

  void _openExamInResultsAndAssessment(Map<String, dynamic> exam,
      {int tab = 3}) {
    final base = getExamsBaseRoute(context);
    final raRoute = base.startsWith('/teacher')
        ? '/teacher/results-assessment'
        : '/admin/results-assessment';
    final targetClasses = (exam['target_classes'] as List? ?? [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final secList = (exam['applicable_sections'] as List? ?? [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final subjName =
        (exam['subject_name'] ?? exam['subject'] ?? '').toString().trim();
    final typeName = (exam['type'] ?? '').toString().trim();
    final typeCode = (exam['assessment_type_code'] ??
            _categoryNameToTypeCode[typeName] ??
            '')
        .toString()
        .trim();
    final term = (exam['term_code'] ?? '').toString().trim();
    final ay = (exam['academic_session'] ?? '').toString().trim();

    final qp = <String, String>{
      'tab': '$tab',
      if ((exam['id'] ?? '').toString().isNotEmpty)
        'examId': exam['id'].toString(),
      if (ay.isNotEmpty) 'ay': ay,
      'term': term.isNotEmpty ? term : 'ALL',
      if (targetClasses.length == 1) 'cls': targetClasses.first,
      if (secList.length == 1) 'sec': secList.first,
      if (subjName.isNotEmpty && subjName != 'General') 'subj': subjName,
      if (typeCode.isNotEmpty) 'type': typeCode,
    };
    final uri = Uri(path: raRoute, queryParameters: qp);
    context.go(uri.toString());
  }

  void _handleExamAction(String action, Map<String, dynamic> exam) async {
    final examId = exam['id']?.toString() ?? '';
    final base = getExamsBaseRoute(context);

    if (action == 'take_exam') {
      context.go('$base/instructions?examId=$examId');
    } else if (action == 'review') {
      context.go('$base/review/$examId');
    } else if (action == 'live_monitoring') {
      context.go('$base/monitor/$examId');
    } else if (action == 'build_paper') {
      context.go('$base/paper-builder?examId=$examId');
    } else if (action == 'marks_entry') {
      if (exam['counts_toward_result'] == false) {
        _openXpImprovementSummaryDialog(exam);
      } else {
        _openExamInResultsAndAssessment(exam, tab: 0);
      }
    } else if (action == 'view_results') {
      if (exam['counts_toward_result'] == false) {
        _openXpImprovementSummaryDialog(exam);
      } else {
        _openExamInResultsAndAssessment(exam, tab: 3);
      }
    } else if (action == 'download_pdf') {
      _downloadExamPdf(examId);
    } else if (action == 'delete') {
      _confirmDeleteExam(exam);
    }
  }

  Widget _buildPaginationBar() {
    final startIdx = _exams.isEmpty ? 0 : (_currentPage - 1) * _pageSize + 1;
    final endIdx = math.min(_currentPage * _pageSize, _totalCount);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text(
              'Showing $startIdx - $endIdx of $_totalCount examinations',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.first_page_rounded, size: 20),
                  onPressed: _currentPage > 1 ? () => _goToPage(1) : null,
                  splashRadius: 18,
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                  onPressed: _currentPage > 1
                      ? () => _goToPage(_currentPage - 1)
                      : null,
                  splashRadius: 18,
                ),
                ...List.generate(math.min(_totalPages, 5), (i) {
                  final pageNum = i + 1;
                  final isCurrent = pageNum == _currentPage;
                  return InkWell(
                    onTap: () => _goToPage(pageNum),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$pageNum',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent
                              ? Colors.white
                              : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  );
                }),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                  onPressed: _currentPage < _totalPages
                      ? () => _goToPage(_currentPage + 1)
                      : null,
                  splashRadius: 18,
                ),
                IconButton(
                  icon: const Icon(Icons.last_page_rounded, size: 20),
                  onPressed: _currentPage < _totalPages
                      ? () => _goToPage(_totalPages)
                      : null,
                  splashRadius: 18,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Rows per page: ',
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                DropdownButtonHideUnderline(
                  child: AppSearchableDropdown<int>.fromMenuItems(
                    value: _pageSize,
                    items: const [
                      DropdownMenuItem(value: 10, child: Text('10')),
                      DropdownMenuItem(value: 25, child: Text('25')),
                      DropdownMenuItem(value: 50, child: Text('50')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _pageSize = val;
                          _currentPage = 1;
                        });
                        _loadExamsTable();
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _goToPage(int page) {
    setState(() => _currentPage = page);
    _loadExamsTable();
  }

  // ============================================================================
  // 6. BOTTOM ANALYTICS (EXAM PERFORMANCE BAR CHART, TOP PERFORMERS & RECENT ACTIVITY)
  // ============================================================================

  Widget _buildBottomAnalyticsRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 1050;
        final isMedium =
            constraints.maxWidth >= 650 && constraints.maxWidth < 1050;

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 50, child: _buildExamPerformanceCard()),
              const SizedBox(width: 16),
              Expanded(flex: 25, child: _buildTopPerformersCard()),
              const SizedBox(width: 16),
              Expanded(flex: 25, child: _buildRecentActivityCard()),
            ],
          );
        } else if (isMedium) {
          return Column(
            children: [
              _buildExamPerformanceCard(),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _buildTopPerformersCard()),
                  const SizedBox(width: 16),
                  Expanded(child: _buildRecentActivityCard()),
                ],
              ),
            ],
          );
        }

        return Column(
          children: [
            _buildExamPerformanceCard(),
            const SizedBox(height: 16),
            _buildTopPerformersCard(),
            const SizedBox(height: 16),
            _buildRecentActivityCard(),
          ],
        );
      },
    );
  }

  Widget _buildExamPerformanceCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.insert_chart_outlined_rounded,
                      color: Theme.of(context).colorScheme.primary, size: 18),
                  const SizedBox(width: 8),
                  Text('Exam Performance',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                ],
              ),
              Row(
                children: [
                  _buildLegendIndicator(
                      color: Theme.of(context).colorScheme.primary,
                      label: 'Pass %'),
                  const SizedBox(width: 12),
                  _buildLegendIndicator(
                      color: const Color(0xFFC084FC), label: 'Fail %'),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          // Custom Bar Chart representation matching UI
          SizedBox(
            height: 160,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Y-axis labels
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('100%',
                        style: TextStyle(fontSize: 9.5, color: _textSecondary)),
                    Text('75%',
                        style: TextStyle(fontSize: 9.5, color: _textSecondary)),
                    Text('50%',
                        style: TextStyle(fontSize: 9.5, color: _textSecondary)),
                    Text('25%',
                        style: TextStyle(fontSize: 9.5, color: _textSecondary)),
                    Text('0%',
                        style: TextStyle(fontSize: 9.5, color: _textSecondary)),
                  ],
                ),
                const SizedBox(width: 10),
                VerticalDivider(width: 1, color: _cardBorder),
                const SizedBox(width: 10),
                // Monthly bars
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: _performanceChart.map((m) {
                      final passPct = (m['pass_pct'] as num? ?? 85).toDouble();
                      final failPct = (m['fail_pct'] as num? ?? 15).toDouble();
                      final monthName = m['month']?.toString() ?? 'Aug';

                      return Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Container(
                                width: 10,
                                height: 120 * (passPct / 100),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.primary,
                                  borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(3)),
                                ),
                              ),
                              const SizedBox(width: 3),
                              Container(
                                width: 10,
                                height: 120 * (failPct / 100),
                                decoration: const BoxDecoration(
                                  color: Color(0xFFC084FC),
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(3)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(monthName,
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: _textSecondary,
                                  fontWeight: FontWeight.w500)),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendIndicator({required Color color, required String label}) {
    return Row(
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(
                fontSize: 11,
                color: _textSecondary,
                fontWeight: FontWeight.w500)),
      ],
    );
  }

  Widget _buildTopPerformersCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.emoji_events_rounded,
                      color: Color(0xFFEAB308), size: 18),
                  const SizedBox(width: 8),
                  Text('Top Performers',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                ],
              ),
              InkWell(
                onTap: () {
                  if (_exams.isNotEmpty) {
                    _openExamInResultsAndAssessment(_exams.first, tab: 3);
                  } else {
                    final base = getExamsBaseRoute(context);
                    context.go(base.startsWith('/teacher')
                        ? '/teacher/results-assessment?tab=3'
                        : '/admin/results-assessment?tab=3');
                  }
                },
                child: Text('View All →',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...List.generate(_topPerformers.length, (idx) {
            final p = _topPerformers[idx];
            final rank = idx + 1;
            Color medalColor = const Color(0xFFEAB308); // Gold
            if (rank == 2) medalColor = const Color(0xFF94A3B8); // Silver
            if (rank == 3) medalColor = const Color(0xFFD97706); // Bronze

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _innerCardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _cardBorder),
              ),
              child: Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                        color: medalColor.withValues(alpha: 0.18),
                        shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Text('$rank',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: medalColor)),
                  ),
                  const SizedBox(width: 12),
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.2),
                    child: Text(
                      (p['name']?.toString() ?? 'S')[0],
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p['name'] ?? 'Student',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _textPrimary)),
                        Text(
                            '${p['class'] ?? 'Class 10'} • ${p['score_pct'] ?? 98.0}%',
                            style:
                                TextStyle(fontSize: 11, color: _textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // ============================================================================
  // 7. RIGHT COLUMN CARDS (CALENDAR, QUICK ACTIONS, RECENT ACTIVITIES)
  // ============================================================================

  Widget _buildExamCalendarCard() {
    final year = _currentCalendarMonth.year;
    final month = _currentCalendarMonth.month;
    final monthName = _monthName(month);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final firstWeekday = DateTime(year, month, 1).weekday % 7; // Sunday=0

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Exam Calendar',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary)),
              InkWell(
                onTap: () {
                  try {
                    context.go(
                        _isStudent ? '/student/calendar' : '/admin/calendar');
                  } catch (_) {}
                },
                child: Text('View All →',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Month navigator
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: Icon(Icons.chevron_left_rounded,
                    size: 20, color: _textSecondary),
                onPressed: () {
                  setState(
                      () => _currentCalendarMonth = DateTime(year, month - 1));
                },
                splashRadius: 16,
              ),
              Text(
                '$monthName $year',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary),
              ),
              IconButton(
                icon: Icon(Icons.chevron_right_rounded,
                    size: 20, color: _textSecondary),
                onPressed: () {
                  setState(
                      () => _currentCalendarMonth = DateTime(year, month + 1));
                },
                splashRadius: 16,
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Day initials
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('Sun',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Mon',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Tue',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Wed',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Thu',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Fri',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
              Text('Sat',
                  style: TextStyle(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 8),
          // Days Grid
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: firstWeekday + daysInMonth,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
              childAspectRatio: 1.0,
            ),
            itemBuilder: (context, index) {
              if (index < firstWeekday) return const SizedBox();
              final dayNum = index - firstWeekday + 1;
              final now = DateTime.now();
              final isToday =
                  year == now.year && month == now.month && dayNum == now.day;
              final isExamDay = _highlightedCalendarDays.contains(dayNum);
              final isFlagshipDay = isToday;
              final isOtherExamDay = isExamDay && !isFlagshipDay;

              return Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isFlagshipDay
                      ? Theme.of(context).colorScheme.primary
                      : (isOtherExamDay
                          ? Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.15)
                          : Colors.transparent),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$dayNum',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight:
                        isFlagshipDay ? FontWeight.w700 : FontWeight.w500,
                    color: isFlagshipDay
                        ? Colors.white
                        : (isOtherExamDay
                            ? Theme.of(context).colorScheme.primary
                            : _textPrimary),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsCard() {
    if (_isStudent) {
      Map<String, dynamic>? nextLiveExam;
      for (final ex in _exams) {
        if (_isWithinTakeWindow(ex)) {
          nextLiveExam = ex;
          break;
        }
      }
      Map<String, dynamic>? latestPublished;
      for (final ex in _exams) {
        if (ex['can_view_result'] == true) {
          latestPublished = ex;
          break;
        }
      }

      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _cardBorder),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
                blurRadius: 6,
                offset: const Offset(0, 2)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Student Actions',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary)),
            const SizedBox(height: 12),
            if (nextLiveExam != null)
              _buildQuickActionItem(
                icon: Icons.play_circle_fill_rounded,
                iconColor: Theme.of(context).colorScheme.primary,
                label: 'Take "${nextLiveExam['title']}"',
                onTap: () {
                  final base = getExamsBaseRoute(context);
                  context
                      .go('$base/instructions?examId=${nextLiveExam!['id']}');
                },
              ),
            if (latestPublished != null)
              _buildQuickActionItem(
                icon: Icons.fact_check_rounded,
                iconColor: const Color(0xFF7C3AED),
                label: 'Review "${latestPublished['title']}"',
                onTap: () {
                  final base = getExamsBaseRoute(context);
                  context.go('$base/review/${latestPublished!['id']}');
                },
              ),
            _buildQuickActionItem(
              icon: Icons.emoji_events_rounded,
              iconColor: const Color(0xFF16A34A),
              label: 'My Official Results',
              onTap: () => context.go('/student/results'),
            ),
            _buildQuickActionItem(
              icon: Icons.calendar_month_rounded,
              iconColor: const Color(0xFFEA580C),
              label: 'Full Exam Calendar',
              onTap: () => context.go('/student/calendar'),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Quick Actions',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildQuickActionItem(
            icon: Icons.calendar_today_rounded,
            iconColor: Theme.of(context).colorScheme.primary,
            label: 'Create Exam',
            onTap: () => _openCreateExamDialog(context),
          ),
          _buildQuickActionItem(
            icon: Icons.quiz_outlined,
            iconColor: const Color(0xFF16A34A),
            label: 'Add Question',
            onTap: () {
              final base = getExamsBaseRoute(context);
              context.go('$base/question-bank');
            },
          ),
          _buildQuickActionItem(
            icon: Icons.monitor_heart_rounded,
            iconColor: const Color(0xFF0D9488),
            label: 'Live Exam Monitoring',
            onTap: () {
              if (_exams.isNotEmpty) {
                final onlineExam = _exams.firstWhere(
                  (e) =>
                      (e['exam_mode'] ?? e['exam_type'] ?? '')
                          .toString()
                          .toLowerCase() ==
                      'online',
                  orElse: () => _exams.first,
                );
                final base = getExamsBaseRoute(context);
                context.go('$base/monitor/${onlineExam['id']}');
              }
            },
          ),
          _buildQuickActionItem(
            icon: Icons.published_with_changes_rounded,
            iconColor: const Color(0xFFEA580C),
            label: 'Publish Result',
            onTap: () {
              final base = getExamsBaseRoute(context);
              context.go(base.startsWith('/teacher')
                  ? '/teacher/results-assessment?tab=4'
                  : '/admin/results-assessment?tab=4');
            },
          ),
          _buildQuickActionItem(
            icon: Icons.analytics_outlined,
            iconColor: const Color(0xFF9333EA),
            label: 'View Results',
            onTap: () {
              if (_exams.isNotEmpty) {
                _openExamInResultsAndAssessment(_exams.first, tab: 3);
              } else {
                final base = getExamsBaseRoute(context);
                context.go(base.startsWith('/teacher')
                    ? '/teacher/results-assessment?tab=3'
                    : '/admin/results-assessment?tab=3');
              }
            },
          ),
        ],
      ),
    );
  }

  void _showStudentExamDetailsDialog(Map<String, dynamic> ex) {
    final canViewResult = ex['can_view_result'] == true;
    final canReview = ex['can_review'] == true;
    final isSubmitted = ex['is_submitted'] == true;
    final isExamOver = ex['is_exam_over'] == true;
    final examId = ex['id']?.toString() ?? '';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.assignment_rounded,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ex['title']?.toString() ?? 'Examination Details',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _studentInfoRow('Subject',
                    '${ex['subject_name'] ?? ex['subject'] ?? 'General'}'),
                _studentInfoRow('Exam Type', '${ex['type'] ?? 'Exam'}'),
                _studentInfoRow('Schedule Date',
                    '${ex['date'] ?? '-'} • ${ex['time'] ?? '09:00 AM'}'),
                _studentInfoRow(
                    'Duration', '${ex['duration_minutes'] ?? 60} mins'),
                _studentInfoRow('Marks / Passing',
                    '${ex['total_marks'] ?? 100} / ${ex['passing_marks'] ?? 33}'),
                _studentInfoRow('Venue / Mode',
                    '${ex['venue'] ?? ex['exam_mode'] ?? 'Online Portal'}'),
                _studentInfoRow('Status', '${ex['status'] ?? 'Scheduled'}'),
                if (canViewResult && ex['obtained_score'] != null) ...[
                  const Divider(height: 18),
                  _studentInfoRow('Obtained Score',
                      '${ex['obtained_score']} / ${ex['total_marks'] ?? 100} (${ex['percentage'] ?? '-'}%)'),
                  _studentInfoRow('Qualification',
                      ex['is_pass'] == true ? 'PASSED' : 'NOT QUALIFIED'),
                ] else if (isSubmitted && !isExamOver) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Your submission is recorded. Scores & answer review will unlock after the examination window closes or results are published.',
                      style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF92400E),
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
                if ((ex['syllabus'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Syllabus',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                  const SizedBox(height: 4),
                  Text('${ex['syllabus']}',
                      style: TextStyle(fontSize: 12, color: _textSecondary)),
                ],
                if ((ex['instructions'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Instructions',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                  const SizedBox(height: 4),
                  Text('${ex['instructions']}',
                      style: TextStyle(fontSize: 12, color: _textSecondary)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (canReview)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                final base = getExamsBaseRoute(context);
                context.go('$base/review/$examId');
              },
              icon: const Icon(Icons.fact_check_rounded, size: 16),
              label: const Text('Open Post-Exam Review'),
            ),
        ],
      ),
    );
  }

  Widget _studentInfoRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 12, color: _textSecondary)),
          Flexible(
            child: Text(v,
                textAlign: TextAlign.end,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary)),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionItem({
    required IconData icon,
    required Color iconColor,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentActivityCard() {
    final activities = _recentActivities.isNotEmpty
        ? _recentActivities
        : [
            {
              'title': 'Mid Term Results Published',
              'description': 'Class 9 • 01 Mar 2026, 04:30 PM',
              'icon': 'check_circle',
              'color': 'green'
            },
            {
              'title': 'Annual Exam Scheduled',
              'description': 'Class 10 • 01 Mar 2026, 11:20 AM',
              'icon': 'calendar_today',
              'color': 'blue'
            },
            {
              'title': 'Question Paper Uploaded',
              'description': 'Class 12 • 28 Feb 2026, 05:15 PM',
              'icon': 'description',
              'color': 'purple'
            },
          ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Recent Activity',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary)),
              InkWell(
                onTap: () {
                  try {
                    context.go(
                        _isStudent ? '/student/calendar' : '/admin/calendar');
                  } catch (_) {}
                },
                child: Text('View All →',
                    style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...activities.map((act) {
            Color dotColor = const Color(0xFF16A34A);
            IconData iconData = Icons.check_circle_outline_rounded;
            if (act['color'] == 'blue') {
              dotColor = Theme.of(context).colorScheme.primary;
              iconData = Icons.calendar_today_rounded;
            } else if (act['color'] == 'purple') {
              dotColor = const Color(0xFF9333EA);
              iconData = Icons.description_outlined;
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: dotColor.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(iconData, size: 14, color: dotColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(act['title'] ?? 'Activity',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _textPrimary)),
                        const SizedBox(height: 2),
                        Text(act['description'] ?? '',
                            style:
                                TextStyle(fontSize: 11, color: _textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // ============================================================================
  // 8. POPUPS & DIALOGS (CREATE / EDIT, SCHEDULE, MARKS, RESULTS)
  // ============================================================================

  void _openCreateExamDialog(BuildContext context) {
    _showExamFormDialog(context, exam: null);
  }

  void _openEditExamDialog(Map<String, dynamic> exam) {
    _showExamFormDialog(context, exam: exam);
  }

  void _showExamFormDialog(BuildContext context, {Map<String, dynamic>? exam}) {
    final isEdit = exam != null;
    final titleController = TextEditingController(text: exam?['title'] ?? '');
    final codeController =
        TextEditingController(text: exam?['exam_code'] ?? 'EXAM-2026-001');
    final durationController =
        TextEditingController(text: '${exam?['duration_minutes'] ?? 120}');
    final marksController =
        TextEditingController(text: '${exam?['total_marks'] ?? 100}');
    final passingController =
        TextEditingController(text: '${exam?['passing_marks'] ?? 33}');
    final xpRewardController = TextEditingController(
        text:
            '${exam?['xp_reward'] ?? (exam?['counts_toward_result'] == false ? 50 : 0)}');
    final instructionsController = TextEditingController(
        text: exam?['instructions'] ??
            '1. All questions are compulsory.\n2. Write clearly and legibly.\n3. Verify question count before beginning.');

    bool countsTowardResult = exam?['counts_toward_result'] != false;

    // 1. Dynamic Academic Sessions (Financial Years)
    final sessionOptions = _academicSessionLookups.isNotEmpty
        ? _academicSessionLookups
            .map((s) => s.name.trim())
            .where((n) => n.isNotEmpty)
            .toSet()
            .toList()
        : ['2026-27', '2025-26', '2024-25'];
    String selectedSession =
        (exam?['academic_session'] ?? '').toString().trim();
    if (selectedSession.isEmpty) {
      selectedSession = sessionOptions.first;
    } else if (!sessionOptions.contains(selectedSession)) {
      sessionOptions.insert(0, selectedSession);
    }

    // 1b. Optional Term (synced with ASSESSMENT_TERM)
    final termOptions = <Map<String, String>>[
      {'code': 'NONE', 'name': 'None (Optional / Standalone)'},
      ..._termLookups.map((t) => {
            'code': (t['code'] ?? t['name'] ?? '').toString(),
            'name': (t['label'] ?? t['name'] ?? t['code'] ?? '').toString(),
          }),
    ];
    String selectedTerm = (exam?['term_code'] ?? '').toString().trim();
    if (selectedTerm.isEmpty ||
        !termOptions.any((t) => t['code'] == selectedTerm)) {
      selectedTerm = 'NONE';
    }

    // 2. Dynamic Exam Categories (unified with Results & Assessment Settings; excludes Assignment/Classwork)
    final categoryOptions = _examCategoryLookups.isNotEmpty
        ? _examCategoryLookups
            .map((c) => c.name.trim())
            .where((n) => n.isNotEmpty)
            .toSet()
            .toList()
        : [
            'Unit Test',
            'Mid Term',
            'Term Exam',
            'Practical',
            'Pre Board',
            'Mock Test',
          ];
    String selectedCategory =
        (exam?['type'] ?? exam?['exam_category'] ?? categoryOptions.first)
            .toString()
            .trim();
    if (!categoryOptions.contains(selectedCategory)) {
      categoryOptions.insert(0, selectedCategory);
    }

    // 3. Dynamic Exam Modes
    final modeOptions = _examModeLookups.isNotEmpty
        ? _examModeLookups
        : const [
            QuestionBankLookupItem(code: 'offline', name: 'Offline / Paper'),
            QuestionBankLookupItem(code: 'online', name: 'Online / CBT'),
            QuestionBankLookupItem(code: 'hybrid', name: 'Hybrid'),
          ];
    String selectedMode =
        (exam?['exam_mode'] ?? exam?['exam_type'] ?? 'offline')
            .toString()
            .toLowerCase()
            .trim();
    if (!modeOptions.any((m) => m.code.toLowerCase().trim() == selectedMode)) {
      selectedMode = modeOptions.first.code.toLowerCase().trim();
    }

    // 4. Status Options
    final statusOptions = [
      'Scheduled',
      'Ongoing',
      'Completed',
      'Draft',
      'Cancelled'
    ];
    String currentRawStatus = (exam?['status'] ?? 'Scheduled').toString();
    String selectedStatus = statusOptions.firstWhere(
      (s) => s.toLowerCase() == currentRawStatus.toLowerCase(),
      orElse: () => 'Scheduled',
    );

    // 5. Date & Time
    DateTime selectedDate = DateTime.now().add(const Duration(days: 7));
    if (exam?['exam_date'] != null) {
      selectedDate =
          DateTime.tryParse(exam!['exam_date'].toString()) ?? selectedDate;
    } else if (exam?['start_time'] != null) {
      try {
        selectedDate = DateTime.parse(exam!['start_time'].toString());
      } catch (_) {}
    }

    TimeOfDay selectedTime = const TimeOfDay(hour: 9, minute: 0);
    if (exam?['start_time'] != null) {
      try {
        final rawSt = exam!['start_time'].toString();
        if (rawSt.contains('T')) {
          final dt = DateTime.parse(rawSt);
          selectedTime = TimeOfDay(hour: dt.hour, minute: dt.minute);
        } else if (rawSt.contains(':')) {
          final parts = rawSt.split(':');
          final h = int.tryParse(parts[0]) ?? 9;
          final m = parts.length > 1
              ? (int.tryParse(parts[1].split(' ')[0]) ?? 0)
              : 0;
          final isPm = rawSt.toLowerCase().contains('pm') && h < 12;
          selectedTime = TimeOfDay(hour: isPm ? h + 12 : h, minute: m);
        }
      } catch (_) {}
    }

    // 6. Multiselect Classes (sourced dynamically from Class Management SSOT)
    final Set<String> selectedClasses = {};
    if (exam?['target_classes'] is List) {
      for (final c in exam!['target_classes'] as List) {
        if (c is String && c.trim().isNotEmpty) selectedClasses.add(c.trim());
        if (c is Map && c['name'] != null) {
          selectedClasses.add(c['name'].toString().trim());
        }
      }
    } else if (exam?['class'] != null &&
        exam!['class'].toString().trim().isNotEmpty &&
        exam['class'] != 'General') {
      selectedClasses.add(exam['class'].toString().trim());
    }

    // 7. Multiselect Sections (sourced dynamically from Class Management SSOT)
    final Set<String> selectedSections = {};
    if (exam?['applicable_sections'] is List) {
      for (final s in exam!['applicable_sections'] as List) {
        if (s is String && s.trim().isNotEmpty) selectedSections.add(s.trim());
        if (s is Map && s['name'] != null) {
          selectedSections.add(s['name'].toString().trim());
        }
      }
    }

    // Cascading primary Class -> Section -> Subject state
    String selectedPrimaryClass =
        selectedClasses.isNotEmpty ? selectedClasses.first : 'ALL';
    if (selectedPrimaryClass == 'All Classes' ||
        selectedPrimaryClass == 'General') {
      selectedPrimaryClass = 'ALL';
    }
    String selectedPrimarySection =
        selectedSections.isNotEmpty ? selectedSections.first : 'ALL';
    if (selectedPrimarySection == 'All') {
      selectedPrimarySection = 'ALL';
    }
    String selectedSubject =
        (exam?['subject_name'] ?? exam?['subject'] ?? '').toString().trim();

    bool isSubmitting = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          // Build dynamic list of classes from Class Management SSOT
          final List<String> availableClassNames = [];
          if (_classesWithSections.isNotEmpty) {
            for (final cm in _classesWithSections) {
              final cname = cm['name']?.toString().trim();
              if (cname != null &&
                  cname.isNotEmpty &&
                  !availableClassNames.contains(cname)) {
                availableClassNames.add(cname);
              }
            }
          } else {
            availableClassNames.addAll(
              _classList
                  .where((c) => c != 'All Classes' && c.trim().isNotEmpty)
                  .toSet(),
            );
          }

          // Build dynamic list of sections matching selected classes from Class Management SSOT
          final List<Map<String, dynamic>> availableSections = [];
          for (final cm in _classesWithSections) {
            final cname = cm['name']?.toString().trim() ?? '';
            if (selectedClasses.isEmpty || selectedClasses.contains(cname)) {
              final secs = cm['sections'] as List? ?? [];
              for (final s in secs) {
                if (s is Map) {
                  final sname = s['name']?.toString().trim() ?? '';
                  final disp =
                      s['display_name']?.toString().trim() ?? '$cname - $sname';
                  if (sname.isNotEmpty) {
                    availableSections.add({
                      'name': sname,
                      'class_name': cname,
                      'display_name': disp,
                    });
                  }
                }
              }
            }
          }

          return Dialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            backgroundColor: _cardBg,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: _cardBorder),
            ),
            child: Container(
              width: math.min(720.0, MediaQuery.sizeOf(ctx).width - 32),
              constraints: BoxConstraints(
                maxHeight: math.min(780.0, MediaQuery.sizeOf(ctx).height * 0.9),
              ),
              padding: EdgeInsets.all(
                  MediaQuery.sizeOf(ctx).width < 600 ? 16 : 24),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Dialog Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(Icons.school_rounded,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  isEdit
                                      ? 'Edit Examination'
                                      : 'Create Examination',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: _textPrimary),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded,
                              size: 20, color: _textSecondary),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    Divider(height: 24, color: _cardBorder),

                    // Title & Exam Code
                    Row(
                      children: [
                        Expanded(
                          flex: 65,
                          child: _buildFormField(
                              'Examination Title *',
                              titleController,
                              'e.g. Annual Examination 2025-26'),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 35,
                          child: _buildFormField(
                              'Exam Code', codeController, 'e.g. EXAM-10-ANN'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Session, Mode, Category
                    // Academic Session & Optional Term Row
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Academic Session',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              Container(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _inputBg,
                                  border: Border.all(color: _cardBorder),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    isExpanded: true,
                                    dropdownColor: _cardBg,
                                    value:
                                        sessionOptions.contains(selectedSession)
                                            ? selectedSession
                                            : sessionOptions.first,
                                    items: sessionOptions
                                        .map((s) => DropdownMenuItem(
                                            value: s,
                                            child: Text(s,
                                                style: TextStyle(
                                                    color: _textPrimary,
                                                    fontSize: 13))))
                                        .toList(),
                                    onChanged: (v) => setDialogState(() =>
                                        selectedSession =
                                            v ?? sessionOptions.first),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Academic Term (Optional)',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              Container(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _inputBg,
                                  border: Border.all(color: _cardBorder),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    isExpanded: true,
                                    dropdownColor: _cardBg,
                                    value: termOptions.any(
                                            (t) => t['code'] == selectedTerm)
                                        ? selectedTerm
                                        : 'NONE',
                                    items: termOptions
                                        .map((t) => DropdownMenuItem(
                                            value: t['code']!,
                                            child: Text(t['name']!,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    color: _textPrimary,
                                                    fontSize: 13))))
                                        .toList(),
                                    onChanged: (v) => setDialogState(
                                        () => selectedTerm = v ?? 'NONE'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  'Exam Category (Synced with Results & Assessment)',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              Container(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _inputBg,
                                  border: Border.all(color: _cardBorder),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    isExpanded: true,
                                    dropdownColor: _cardBg,
                                    value: categoryOptions
                                            .contains(selectedCategory)
                                        ? selectedCategory
                                        : categoryOptions.first,
                                    items: categoryOptions
                                        .map((t) => DropdownMenuItem(
                                            value: t,
                                            child: Text(t,
                                                style: TextStyle(
                                                    color: _textPrimary,
                                                    fontSize: 13))))
                                        .toList(),
                                    onChanged: (v) => setDialogState(() =>
                                        selectedCategory =
                                            v ?? categoryOptions.first),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Exam Mode',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              Container(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _inputBg,
                                  border: Border.all(color: _cardBorder),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    isExpanded: true,
                                    dropdownColor: _cardBg,
                                    value: modeOptions.any((m) =>
                                            m.code.toLowerCase().trim() ==
                                            selectedMode)
                                        ? selectedMode
                                        : modeOptions.first.code
                                            .toLowerCase()
                                            .trim(),
                                    items: modeOptions
                                        .map((m) => DropdownMenuItem(
                                              value:
                                                  m.code.toLowerCase().trim(),
                                              child: Text(m.name,
                                                  style: TextStyle(
                                                      color: _textPrimary,
                                                      fontSize: 13)),
                                            ))
                                        .toList(),
                                    onChanged: (v) => setDialogState(
                                        () => selectedMode = v ?? 'offline'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Evaluation Purpose vs Student Improvement (XP Only) Policy Card
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: countsTowardResult
                            ? Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.08)
                            : const Color(0xFF7C3AED).withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: countsTowardResult
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.30)
                              : const Color(0xFF7C3AED).withValues(alpha: 0.40),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            countsTowardResult
                                ? Icons.fact_check_outlined
                                : Icons.bolt_rounded,
                            size: 20,
                            color: countsTowardResult
                                ? Theme.of(context).colorScheme.primary
                                : const Color(0xFF7C3AED),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  countsTowardResult
                                      ? 'Academic Evaluation Exam (Counts in Results & Report Card)'
                                      : 'Student Improvement / Skill Exam (XP Points Only)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary,
                                  ),
                                ),
                                Text(
                                  countsTowardResult
                                      ? 'Automatically synced to Results & Assessment for grading and rank computation.'
                                      : 'Excluded from academic result sheets; awards XP points to students upon completion.',
                                  style: TextStyle(
                                      fontSize: 11, color: _textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 90,
                            child: TextField(
                              controller: xpRewardController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                  fontSize: 12.5, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'XP Reward',
                                isDense: true,
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Switch(
                            value: countsTowardResult,
                            onChanged: (v) {
                              setDialogState(() {
                                countsTowardResult = v;
                                if (!v &&
                                    (int.tryParse(xpRewardController.text) ??
                                            0) ==
                                        0) {
                                  xpRewardController.text = '50';
                                }
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 1. CASCADING CLASS -> SECTION -> SUBJECT TARGETING (Class Management SSOT)
                    Builder(builder: (context) {
                      final classDropdownItems = [
                        'ALL',
                        ...availableClassNames
                      ];
                      if (!classDropdownItems.contains(selectedPrimaryClass)) {
                        selectedPrimaryClass = 'ALL';
                      }

                      final sectionDropdownItems = <String>['ALL'];
                      for (final cm in _classesWithSections) {
                        final cname = cm['name']?.toString().trim() ?? '';
                        if (selectedPrimaryClass == 'ALL' ||
                            cname.toLowerCase() ==
                                selectedPrimaryClass.toLowerCase()) {
                          final secs = cm['sections'] as List? ?? [];
                          for (final s in secs) {
                            if (s is Map) {
                              final sname = s['name']?.toString().trim() ?? '';
                              if (sname.isNotEmpty &&
                                  !sectionDropdownItems.contains(sname)) {
                                sectionDropdownItems.add(sname);
                              }
                            }
                          }
                        }
                      }
                      if (!sectionDropdownItems
                          .contains(selectedPrimarySection)) {
                        selectedPrimarySection = 'ALL';
                      }

                      final cascadingSubjects = <String>[];
                      for (final off in _subjectOfferings) {
                        final oCls =
                            (off['class_name'] ?? '').toString().trim();
                        final oSec = (off['section_name'] ?? 'ALL_SECTIONS')
                            .toString()
                            .trim();
                        final oSub =
                            (off['subject_name'] ?? '').toString().trim();
                        if (oSub.isEmpty) continue;
                        final clsMatch = selectedPrimaryClass == 'ALL' ||
                            oCls.toLowerCase() ==
                                selectedPrimaryClass.toLowerCase();
                        final secMatch = selectedPrimarySection == 'ALL' ||
                            oSec == 'ALL_SECTIONS' ||
                            oSec.toLowerCase() ==
                                selectedPrimarySection.toLowerCase();
                        if (clsMatch &&
                            secMatch &&
                            !cascadingSubjects.contains(oSub)) {
                          cascadingSubjects.add(oSub);
                        }
                      }
                      if (cascadingSubjects.isEmpty) {
                        for (final s in _allSubjects) {
                          final sname = (s['name'] ?? '').toString().trim();
                          if (sname.isNotEmpty &&
                              !cascadingSubjects.contains(sname)) {
                            cascadingSubjects.add(sname);
                          }
                        }
                      }
                      if (cascadingSubjects.isEmpty) {
                        cascadingSubjects.add('General');
                      }
                      if (selectedSubject.isEmpty ||
                          !cascadingSubjects.contains(selectedSubject)) {
                        selectedSubject = cascadingSubjects.first;
                      }

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _innerCardBg,
                          border: Border.all(color: _cardBorder),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.account_tree_outlined,
                                    size: 16,
                                    color:
                                        Theme.of(context).colorScheme.primary),
                                const SizedBox(width: 6),
                                Text(
                                  'Cascading Target (Class → Section → Subject)',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: _textPrimary),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('1. Class',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: _textSecondary)),
                                      const SizedBox(height: 4),
                                      Container(
                                        height: 40,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        decoration: BoxDecoration(
                                          color: _inputBg,
                                          border:
                                              Border.all(color: _cardBorder),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            isExpanded: true,
                                            dropdownColor: _cardBg,
                                            value: selectedPrimaryClass,
                                            items: classDropdownItems
                                                .map((c) => DropdownMenuItem(
                                                      value: c,
                                                      child: Text(
                                                        c == 'ALL'
                                                            ? 'All Classes'
                                                            : c,
                                                        style: TextStyle(
                                                            color: _textPrimary,
                                                            fontSize: 12.5),
                                                      ),
                                                    ))
                                                .toList(),
                                            onChanged: (v) {
                                              setDialogState(() {
                                                selectedPrimaryClass =
                                                    v ?? 'ALL';
                                                selectedClasses.clear();
                                                if (selectedPrimaryClass !=
                                                    'ALL') {
                                                  selectedClasses.add(
                                                      selectedPrimaryClass);
                                                }
                                                selectedPrimarySection = 'ALL';
                                                selectedSections.clear();
                                                selectedSubject = '';
                                              });
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('2. Section (by Class)',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: _textSecondary)),
                                      const SizedBox(height: 4),
                                      Container(
                                        height: 40,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        decoration: BoxDecoration(
                                          color: _inputBg,
                                          border:
                                              Border.all(color: _cardBorder),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            isExpanded: true,
                                            dropdownColor: _cardBg,
                                            value: selectedPrimarySection,
                                            items: sectionDropdownItems
                                                .map((s) => DropdownMenuItem(
                                                      value: s,
                                                      child: Text(
                                                        s == 'ALL'
                                                            ? 'All Sections'
                                                            : 'Section $s',
                                                        style: TextStyle(
                                                            color: _textPrimary,
                                                            fontSize: 12.5),
                                                      ),
                                                    ))
                                                .toList(),
                                            onChanged: (v) {
                                              setDialogState(() {
                                                selectedPrimarySection =
                                                    v ?? 'ALL';
                                                selectedSections.clear();
                                                if (selectedPrimarySection !=
                                                    'ALL') {
                                                  selectedSections.add(
                                                      selectedPrimarySection);
                                                }
                                                selectedSubject = '';
                                              });
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('3. Subject (by Section)',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: _textSecondary)),
                                      const SizedBox(height: 4),
                                      Container(
                                        height: 40,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        decoration: BoxDecoration(
                                          color: _inputBg,
                                          border:
                                              Border.all(color: _cardBorder),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            isExpanded: true,
                                            dropdownColor: _cardBg,
                                            value: selectedSubject,
                                            items: cascadingSubjects
                                                .map((s) => DropdownMenuItem(
                                                      value: s,
                                                      child: Text(
                                                        s,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                            color: _textPrimary,
                                                            fontSize: 12.5),
                                                      ),
                                                    ))
                                                .toList(),
                                            onChanged: (v) => setDialogState(
                                                () => selectedSubject = v ??
                                                    cascadingSubjects.first),
                                          ),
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
                    }),
                    const SizedBox(height: 12),

                    // Optional multi-class & multi-section chips when targeting multiple classes together
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _innerCardBg,
                        border: Border.all(color: _cardBorder),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.class_outlined,
                                      size: 16,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Target Classes (Class Management)',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: _textPrimary),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: _textSecondary.withValues(
                                          alpha: 0.12),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text('Optional • Multiselect',
                                        style: TextStyle(
                                            fontSize: 10,
                                            color: _textSecondary)),
                                  ),
                                ],
                              ),
                              if (selectedClasses.isNotEmpty)
                                TextButton(
                                  onPressed: () => setDialogState(
                                      () => selectedClasses.clear()),
                                  style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero),
                                  child: const Text('Clear All',
                                      style: TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.redAccent)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: availableClassNames.map((cName) {
                              final isSelected =
                                  selectedClasses.contains(cName);
                              return FilterChip(
                                label: Text(cName,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: isSelected
                                            ? Colors.white
                                            : _textPrimary,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500)),
                                selected: isSelected,
                                selectedColor:
                                    Theme.of(context).colorScheme.primary,
                                backgroundColor: _inputBg,
                                checkmarkColor: Colors.white,
                                side: BorderSide(
                                    color: isSelected
                                        ? Theme.of(context).colorScheme.primary
                                        : _cardBorder),
                                onSelected: (sel) {
                                  setDialogState(() {
                                    if (sel) {
                                      selectedClasses.add(cName);
                                    } else {
                                      selectedClasses.remove(cName);
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 2. CLASS MANAGEMENT SSOT: MULTISELECT SECTIONS (OPTIONAL)
                    if (availableSections.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _innerCardBg,
                          border: Border.all(color: _cardBorder),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.meeting_room_outlined,
                                        size: 16,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Applicable Sections (Class Management)',
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: _textPrimary),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: _textSecondary.withValues(
                                            alpha: 0.12),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text('Optional • Multiselect',
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: _textSecondary)),
                                    ),
                                  ],
                                ),
                                if (selectedSections.isNotEmpty)
                                  TextButton(
                                    onPressed: () => setDialogState(
                                        () => selectedSections.clear()),
                                    style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero),
                                    child: const Text('Clear All',
                                        style: TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.redAccent)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: availableSections.map((sec) {
                                final sname = sec['name']?.toString() ?? '';
                                final isSelected =
                                    selectedSections.contains(sname);
                                return FilterChip(
                                  label: Text(
                                    sec['display_name']?.toString() ?? sname,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: isSelected
                                            ? Colors.white
                                            : _textPrimary,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500),
                                  ),
                                  selected: isSelected,
                                  selectedColor: const Color(0xFF0D9488),
                                  backgroundColor: _inputBg,
                                  checkmarkColor: Colors.white,
                                  side: BorderSide(
                                      color: isSelected
                                          ? const Color(0xFF0D9488)
                                          : _cardBorder),
                                  onSelected: (sel) {
                                    setDialogState(() {
                                      if (sel) {
                                        selectedSections.add(sname);
                                      } else {
                                        selectedSections.remove(sname);
                                      }
                                    });
                                  },
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Date, Start Time & Status
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Exam Date',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final d = await showDatePicker(
                                    context: context,
                                    initialDate: selectedDate,
                                    firstDate: DateTime.now()
                                        .subtract(const Duration(days: 365)),
                                    lastDate: DateTime.now()
                                        .add(const Duration(days: 365)),
                                  );
                                  if (d != null) {
                                    setDialogState(() => selectedDate = d);
                                  }
                                },
                                child: Container(
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: _inputBg,
                                    border: Border.all(color: _cardBorder),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                          '${selectedDate.day} ${_monthName(selectedDate.month)} ${selectedDate.year}',
                                          style: TextStyle(
                                              fontSize: 13,
                                              color: _textPrimary)),
                                      Icon(Icons.calendar_month_outlined,
                                          size: 16, color: _textSecondary),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Start Time',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final t = await showTimePicker(
                                      context: context,
                                      initialTime: selectedTime);
                                  if (t != null) {
                                    setDialogState(() => selectedTime = t);
                                  }
                                },
                                child: Container(
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: _inputBg,
                                    border: Border.all(color: _cardBorder),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(selectedTime.format(context),
                                          style: TextStyle(
                                              fontSize: 13,
                                              color: _textPrimary)),
                                      Icon(Icons.access_time_rounded,
                                          size: 16, color: _textSecondary),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Examination Status',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              const SizedBox(height: 6),
                              Container(
                                height: 40,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: _inputBg,
                                  border: Border.all(color: _cardBorder),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    isExpanded: true,
                                    dropdownColor: _cardBg,
                                    value:
                                        statusOptions.contains(selectedStatus)
                                            ? selectedStatus
                                            : statusOptions.first,
                                    items: statusOptions
                                        .map((st) => DropdownMenuItem(
                                            value: st,
                                            child: Text(st,
                                                style: TextStyle(
                                                    color: _textPrimary,
                                                    fontSize: 13))))
                                        .toList(),
                                    onChanged: (v) => setDialogState(() =>
                                        selectedStatus =
                                            v ?? statusOptions.first),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Total Marks, Passing Marks, Duration
                    Row(
                      children: [
                        Expanded(
                            child: _buildFormField(
                                'Total Marks', marksController, '100',
                                isNumber: true)),
                        const SizedBox(width: 14),
                        Expanded(
                            child: _buildFormField(
                                'Passing Marks', passingController, '33',
                                isNumber: true)),
                        const SizedBox(width: 14),
                        Expanded(
                            child: _buildFormField(
                                'Duration (Mins)', durationController, '120',
                                isNumber: true)),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Instructions
                    _buildFormField('Examination Instructions',
                        instructionsController, 'Instructions for students...',
                        maxLines: 3),
                    const SizedBox(height: 24),

                    // Dialog Actions
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _textSecondary,
                            side: BorderSide(color: _cardBorder),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          onPressed: isSubmitting
                              ? null
                              : () async {
                                  if (titleController.text.trim().isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                            content: Text(
                                                'Please enter an exam title')));
                                    return;
                                  }

                                  setDialogState(() => isSubmitting = true);

                                  final startIso = DateTime(
                                    selectedDate.year,
                                    selectedDate.month,
                                    selectedDate.day,
                                    selectedTime.hour,
                                    selectedTime.minute,
                                  ).toIso8601String();

                                  final effectiveClasses =
                                      selectedClasses.isNotEmpty
                                          ? selectedClasses.toList()
                                          : (selectedPrimaryClass != 'ALL'
                                              ? [selectedPrimaryClass]
                                              : <String>[]);
                                  final effectiveSections =
                                      selectedSections.isNotEmpty
                                          ? selectedSections.toList()
                                          : (selectedPrimarySection != 'ALL'
                                              ? [selectedPrimarySection]
                                              : <String>[]);
                                  final effectiveTerm = selectedTerm == 'NONE'
                                      ? null
                                      : selectedTerm;
                                  final resolvedXp = int.tryParse(
                                          xpRewardController.text.trim()) ??
                                      (countsTowardResult ? 0 : 50);

                                  final payload = {
                                    'title': titleController.text.trim(),
                                    'exam_code': codeController.text.trim(),
                                    'academic_session': selectedSession,
                                    'term_code': effectiveTerm,
                                    'counts_toward_result': countsTowardResult,
                                    'xp_reward': resolvedXp,
                                    'exam_mode': selectedMode,
                                    'type': selectedCategory,
                                    'exam_category': selectedCategory,
                                    'subject': selectedSubject.isNotEmpty
                                        ? selectedSubject
                                        : 'General',
                                    'subject_name': selectedSubject.isNotEmpty
                                        ? selectedSubject
                                        : 'General',
                                    'target_classes': effectiveClasses,
                                    'class': effectiveClasses.isNotEmpty
                                        ? effectiveClasses.first
                                        : 'General',
                                    'applicable_sections': effectiveSections,
                                    'exam_date': selectedDate
                                        .toIso8601String()
                                        .split('T')[0],
                                    'start_time': startIso,
                                    'duration_minutes':
                                        int.tryParse(durationController.text) ??
                                            120,
                                    'total_marks':
                                        int.tryParse(marksController.text) ??
                                            100,
                                    'passing_marks':
                                        int.tryParse(passingController.text) ??
                                            33,
                                    'instructions':
                                        instructionsController.text.trim(),
                                    'status': selectedStatus.toLowerCase(),
                                  };

                                  try {
                                    if (isEdit) {
                                      await _apiService.updateExam(
                                          exam['id'], payload);
                                    } else {
                                      await _apiService.createExam(
                                        title: payload['title'] as String,
                                        subject: payload['subject'] as String,
                                        subjectName:
                                            payload['subject_name'] as String,
                                        academicSession: selectedSession,
                                        termCode: effectiveTerm,
                                        countsTowardResult: countsTowardResult,
                                        xpReward: resolvedXp,
                                        examCode:
                                            payload['exam_code'] as String,
                                        passingMarks:
                                            payload['passing_marks'] as int,
                                        targetClasses: effectiveClasses,
                                        applicableSections: effectiveSections,
                                        startTime: DateTime(
                                          selectedDate.year,
                                          selectedDate.month,
                                          selectedDate.day,
                                          selectedTime.hour,
                                          selectedTime.minute,
                                        ),
                                        examDate: selectedDate,
                                        duration:
                                            '${payload['duration_minutes']} mins',
                                        totalMarks:
                                            payload['total_marks'] as int,
                                        examType: selectedMode,
                                        examCategory: selectedCategory,
                                        instructions:
                                            instructionsController.text.trim(),
                                        status: selectedStatus.toLowerCase(),
                                      );
                                    }
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                    _loadDashboardOverview();
                                    _loadExamsTable();
                                    if (mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                        content: Text(isEdit
                                            ? 'Examination updated successfully'
                                            : 'Examination scheduled successfully'),
                                        backgroundColor:
                                            const Color(0xFF16A34A),
                                      ));
                                    }
                                  } catch (e) {
                                    setDialogState(() => isSubmitting = false);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                        content: Text(
                                            'Failed: ${e.toString().replaceFirst("Exception: ", "")}'),
                                        backgroundColor: Colors.red,
                                      ));
                                    }
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          child: isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : Text(isEdit
                                  ? 'Save Changes'
                                  : 'Schedule Examination'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFormField(
      String label, TextEditingController controller, String hint,
      {bool isNumber = false, int maxLines = 1}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _textPrimary)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: isNumber ? TextInputType.number : TextInputType.text,
          maxLines: maxLines,
          style: TextStyle(fontSize: 13, color: _textPrimary),
          decoration: InputDecoration(
            filled: true,
            fillColor: _inputBg,
            hintText: hint,
            hintStyle: TextStyle(color: _textSecondary, fontSize: 13),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: _cardBorder)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: _cardBorder)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide:
                    BorderSide(color: Theme.of(context).colorScheme.primary)),
          ),
        ),
      ],
    );
  }

  // Marks Entry redirects directly to Results & Assessment Evaluation (tab=0).
  // ============================================================================
  // 10. XP IMPROVEMENT SUMMARY MODAL (NON-ACADEMIC / PRACTICE EXAMS)
  // ============================================================================

  void _openXpImprovementSummaryDialog(Map<String, dynamic> exam) async {
    final examId = exam['id']?.toString() ?? '';
    Map<String, dynamic> resultsData = {};
    bool loading = true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (loading) {
            _apiService.getExamResults(examId).then((res) {
              if (!ctx.mounted) return;
              setDialogState(() {
                resultsData = res['data'] is Map
                    ? Map<String, dynamic>.from(res['data'])
                    : {};
                loading = false;
              });
            }).catchError((_) {
              if (ctx.mounted) setDialogState(() => loading = false);
            });
          }

          final studentList = (resultsData['results'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          final xpPerCompletion =
              int.tryParse('${exam['xp_reward'] ?? 50}') ?? 50;

          return Dialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            backgroundColor: _cardBg,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: _cardBorder),
            ),
            child: Container(
              width: math.min(680.0, MediaQuery.sizeOf(ctx).width - 32),
              constraints: BoxConstraints(
                maxHeight: math.min(580.0, MediaQuery.sizeOf(ctx).height * 0.88),
              ),
              padding: EdgeInsets.all(
                  MediaQuery.sizeOf(ctx).width < 600 ? 16 : 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                'Skill Improvement & XP Progress: ${exam['title']}',
                                style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary)),
                            const SizedBox(height: 4),
                            Text(
                                'Practice / Skill-Building Exam (+$xpPerCompletion XP per completion • Not counted in academic results)',
                                style: TextStyle(
                                    fontSize: 12, color: _textSecondary)),
                          ],
                        ),
                      ),
                      IconButton(
                          icon: Icon(Icons.close_rounded,
                              size: 20, color: _textSecondary),
                          onPressed: () => Navigator.of(ctx).pop()),
                    ],
                  ),
                  Divider(height: 20, color: _cardBorder),
                  Expanded(
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : studentList.isEmpty
                            ? Center(
                                child: Text(
                                    'No student completions recorded yet. Enter completion / marks or let students submit online to earn +$xpPerCompletion XP.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: _textSecondary)))
                            : ListView.builder(
                                itemCount: studentList.length,
                                itemBuilder: (context, idx) {
                                  final st = studentList[idx];
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: _innerCardBg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: _cardBorder),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.bolt_rounded,
                                            color: Color(0xFF7C3AED), size: 22),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                  st['student_name'] ??
                                                      'Student',
                                                  style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: _textPrimary)),
                                              Text(
                                                  'Roll No: ${st['roll_number'] ?? '-'} • ${st['class_name'] ?? 'Class'}',
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      color: _textSecondary)),
                                            ],
                                          ),
                                        ),
                                        Text(
                                            '${st['total_marks_obtained'] ?? '-'} / ${st['max_marks'] ?? 100}',
                                            style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: _textPrimary)),
                                        const SizedBox(width: 12),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF7C3AED)
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Text(
                                              '+$xpPerCompletion XP Earned',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: _isDark
                                                    ? const Color(0xFFC4B5FD)
                                                    : const Color(0xFF6D28D9),
                                              )),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                  ),
                  Divider(height: 20, color: _cardBorder),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          final base = getExamsBaseRoute(context);
                          context.go(base.startsWith('/teacher')
                              ? '/teacher/leaderboard-xp?tab=1'
                              : '/admin/leaderboard-xp?tab=1');
                        },
                        child: const Text('Open Leaderboard & XP'),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _downloadExamPdf(String examId) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Generating printable exam paper PDF...')));
      final pdfBytes = await _apiService.downloadExamPaperPdf(examId);
      final filename =
          'exam_paper_${examId.length > 8 ? examId.substring(0, 8) : examId}.pdf';
      await getDownloadHelper().downloadBytes(pdfBytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Question paper PDF downloaded successfully!'),
            backgroundColor: Colors.green));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('PDF download: $e'),
            backgroundColor: const Color(0xFFDC2626)));
      }
    }
  }

  void _confirmDeleteExam(Map<String, dynamic> exam) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: _cardBorder),
        ),
        title: Text('Delete Examination?',
            style: TextStyle(color: _textPrimary, fontWeight: FontWeight.w700)),
        content: Text(
            'Are you sure you want to delete "${exam['title']}"? This action will cascade delete all scheduled slots and question papers.',
            style: TextStyle(color: _textSecondary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: _textSecondary)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _apiService.deleteExam(exam['id']);
              _loadDashboardOverview();
              _loadExamsTable();
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Examination removed successfully')));
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8))),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
