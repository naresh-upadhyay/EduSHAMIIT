import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/screens/exams/services/exams_api_service.dart';
import 'package:edu_shamiit_core/screens/exams/utils/exam_nav_helper.dart';
import 'package:edu_shamiit_core/utils/download_helper.dart';
import '../widgets/review/review_palette.dart';
import '../widgets/review/review_dialogs.dart';
import '../widgets/review/question_review_tab.dart';
import '../widgets/review/summary_analysis_tab.dart';
import '../widgets/review/topic_performance_tab.dart';
import '../widgets/review/learning_resources_tab.dart';

/// Complete Post-Exam Review, Performance Analytics & Personalized Learning Ecosystem
/// Fully responsive across Mobile, Tablet, and Desktop, and adapts to Light/Dark Theme.
class ExamReviewEcosystemScreen extends ConsumerStatefulWidget {
  final String examId;
  final int initialTab;
  final Map<String, dynamic>? initialReviewDataForTest;

  const ExamReviewEcosystemScreen({
    super.key,
    required this.examId,
    this.initialTab = 0,
    this.initialReviewDataForTest,
  });

  @override
  ConsumerState<ExamReviewEcosystemScreen> createState() => _ExamReviewEcosystemScreenState();
}

class _ExamReviewEcosystemScreenState extends ConsumerState<ExamReviewEcosystemScreen> {
  final _api = ExamsApiService.instance;

  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _reviewData;
  String? _selectedCandidateId;

  late int _activeTab;
  String _questionFilter = 'all';
  String? _questionTopicFilter;
  String? _selectedTopicForResources;
  bool _openPracticeOnResourcesMount = false;
  bool _downloadingPdf = false;

  Timer? _unlockCountdownTimer;
  int _secondsUntilUnlock = 0;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 3);
    if (widget.initialReviewDataForTest != null) {
      _reviewData = widget.initialReviewDataForTest;
      _secondsUntilUnlock = (_reviewData?['review_access']?['seconds_until_unlock'] as num?)?.toInt() ?? 0;
      _isLoading = false;
      _startUnlockTimerIfNeeded();
    } else {
      _loadReview();
    }
  }

  @override
  void didUpdateWidget(covariant ExamReviewEcosystemScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      setState(() => _activeTab = widget.initialTab.clamp(0, 3));
    }
  }

  @override
  void dispose() {
    _unlockCountdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadReview({String? studentId}) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final data = await _api.getExamReview(widget.examId, studentId: studentId ?? _selectedCandidateId);
      if (!mounted) return;
      setState(() {
        _reviewData = data;
        _selectedCandidateId = data['student']?['id']?.toString();
        _secondsUntilUnlock = (data['review_access']?['seconds_until_unlock'] as num?)?.toInt() ?? 0;
        _isLoading = false;
      });
      _startUnlockTimerIfNeeded();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _startUnlockTimerIfNeeded() {
    _unlockCountdownTimer?.cancel();
    if (_secondsUntilUnlock <= 0) return;
    _unlockCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsUntilUnlock > 1) {
        setState(() => _secondsUntilUnlock--);
      } else {
        timer.cancel();
        setState(() => _secondsUntilUnlock = 0);
        _loadReview();
      }
    });
  }

  void _switchTab(int idx, {String? filter, String? topicName, bool openPractice = false}) {
    setState(() {
      _activeTab = idx.clamp(0, 3);
      if (filter != null) _questionFilter = filter;
      if (idx == 0) _questionTopicFilter = topicName;
      if (idx == 3 && topicName != null) _selectedTopicForResources = topicName;
      _openPracticeOnResourcesMount = openPractice;
    });

    // Persist active tab in URL query parameter so browser refresh preserves review tab
    try {
      final state = GoRouterState.of(context);
      final uri = state.uri;
      final newQp = Map<String, String>.from(uri.queryParameters)..['tab'] = '$_activeTab';
      context.replace(uri.replace(queryParameters: newQp).toString());
    } catch (_) {}
  }

  Future<void> _downloadPdf({bool printMode = false}) async {
    if (_downloadingPdf) return;
    setState(() => _downloadingPdf = true);
    try {
      final bytes = await _api.downloadExamReviewPdf(widget.examId, studentId: _selectedCandidateId);
      final title = (_reviewData?['exam']?['title'] ?? 'Exam_Review')
          .toString()
          .replaceAll(RegExp(r'[^\w\s\-]'), '')
          .replaceAll(' ', '_');
      final filename = 'Exam_Review_$title.pdf';
      await getDownloadHelper().downloadBytes(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(printMode ? 'Review PDF prepared for printing: $filename' : 'Downloaded $filename')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _downloadingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);

    if (_isLoading) {
      return Scaffold(
        backgroundColor: p.scaffoldBg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: p.blue),
              const SizedBox(height: 14),
              Text('Loading Post-Exam Review & Personalized Analytics...',
                  style: TextStyle(color: p.textSecondary, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }

    if (_error != null || _reviewData == null) {
      return Scaffold(
        backgroundColor: p.scaffoldBg,
        body: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            margin: const EdgeInsets.all(20),
            padding: const EdgeInsets.all(24),
            decoration: p.cardDecoration(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 46, color: p.red),
                const SizedBox(height: 12),
                Text('Unable to Load Examination Review',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: p.textPrimary)),
                const SizedBox(height: 8),
                Text(_error ?? 'Unknown error', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: p.textSecondary)),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton(onPressed: () => safeGoBack(context), child: const Text('Back to Exams')),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      onPressed: () => _loadReview(),
                      style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final data = _reviewData!;
    final exam = Map<String, dynamic>.from(data['exam'] as Map? ?? {});
    final student = Map<String, dynamic>.from(data['student'] as Map? ?? {});
    final header = Map<String, dynamic>.from(data['completion_header'] as Map? ?? {});
    final summary = Map<String, dynamic>.from(data['summary'] as Map? ?? {});
    final access = Map<String, dynamic>.from(data['review_access'] as Map? ?? {});
    final candidates = (data['candidates'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final isStaff = access['is_staff_view'] == true;

    return Scaffold(
      backgroundColor: p.scaffoldBg,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth;
            final isMobile = ReviewPalette.isMobile(maxW);
            final hPad = isMobile ? 12.0 : 24.0;

            return Column(
              children: [
                _buildTopNavBar(p, student, isStaff, candidates, isMobile),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 28),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1400),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildCompletionBannerCard(p, exam, header, access, isMobile),
                            const SizedBox(height: 14),
                            _buildKpiSummaryStrip(p, summary, maxW),
                            const SizedBox(height: 16),
                            _buildPrimaryTabs(p, isMobile),
                            const SizedBox(height: 16),
                            if (_activeTab == 0)
                              QuestionReviewTab(
                                examId: widget.examId,
                                reviewData: data,
                                initialFilter: _questionFilter,
                                initialTopicFilter: _questionTopicFilter,
                                secondsUntilUnlock: _secondsUntilUnlock,
                                onRefreshReview: () => _loadReview(),
                                onViewTopic: (t) => _switchTab(2, topicName: t),
                                onViewResources: (t) => _switchTab(3, topicName: t),
                              )
                            else if (_activeTab == 1)
                              SummaryAnalysisTab(
                                reviewData: data,
                                onNavigateAction: _switchTab,
                              )
                            else if (_activeTab == 2)
                              TopicPerformanceTab(
                                examId: widget.examId,
                                reviewData: data,
                                initialTopic: _selectedTopicForResources,
                                onRefreshReview: () => _loadReview(),
                                onReviewTopicQuestions: (t, {incorrectOnly = false}) =>
                                    _switchTab(0, filter: incorrectOnly ? 'incorrect' : 'all', topicName: t),
                                onOpenTopicResources: (t) => _switchTab(3, topicName: t),
                              )
                            else
                              LearningResourcesTab(
                                examId: widget.examId,
                                reviewData: data,
                                initialTopic: _selectedTopicForResources,
                                openPracticeOnMount: _openPracticeOnResourcesMount,
                                onRefreshReview: () => _loadReview(),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopNavBar(
    ReviewPalette p,
    Map<String, dynamic> student,
    bool isStaff,
    List<Map<String, dynamic>> candidates,
    bool isMobile,
  ) {
    final sName = student['full_name']?.toString() ?? 'Student';
    final sClass = student['class_name']?.toString() ?? '';

    return Container(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 24, vertical: 10),
      decoration: BoxDecoration(
        color: p.cardBg,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => safeGoBack(context),
            icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
            tooltip: 'Back to Examinations',
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Online Exam', style: TextStyle(fontSize: 13, color: p.textSecondary, fontWeight: FontWeight.w600)),
                Icon(Icons.chevron_right_rounded, size: 16, color: p.textSecondary),
                Text('Attempt Review', style: TextStyle(fontSize: 13.5, color: p.textPrimary, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          if (isStaff && candidates.isNotEmpty) ...[
            if (!isMobile) const SizedBox(width: 8),
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: p.border)),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: candidates.any((c) => c['student_id'] == _selectedCandidateId)
                      ? _selectedCandidateId
                      : candidates.first['student_id'].toString(),
                  dropdownColor: p.cardBg,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary),
                  items: candidates
                      .map((c) => DropdownMenuItem<String>(
                            value: c['student_id'].toString(),
                            child: Text('${c['full_name']} (${c['score'] ?? 'Pending'})'),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _loadReview(studentId: v);
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (isStaff) ...[
            OutlinedButton.icon(
              onPressed: () async {
                final policyOpts = ((_reviewData?['lookups']?['REVIEW_POLICY']) as List? ?? [])
                    .map((e) => Map<String, dynamic>.from(e as Map))
                    .toList();
                final changed = await showDialog<bool>(
                  context: context,
                  builder: (_) => ReviewPolicyDialog(examId: widget.examId, policyOptions: policyOpts),
                );
                if (changed == true) _loadReview();
              },
              icon: Icon(Icons.admin_panel_settings_outlined, size: 16, color: p.blue),
              label: Text(isMobile ? 'Policy' : 'Review Policy & Reports', style: TextStyle(fontSize: 12, color: p.blue)),
              style: OutlinedButton.styleFrom(side: BorderSide(color: p.blueBorder)),
            ),
            const SizedBox(width: 8),
          ],
          if (!isMobile)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: p.blueSoft,
                  child: Text(sName.isNotEmpty ? sName[0].toUpperCase() : 'S',
                      style: TextStyle(color: p.blue, fontWeight: FontWeight.w800, fontSize: 13)),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(sName, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                    if (sClass.isNotEmpty)
                      Text('Class $sClass', style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCompletionBannerCard(
    ReviewPalette p,
    Map<String, dynamic> exam,
    Map<String, dynamic> header,
    Map<String, dynamic> access,
    bool isMobile,
  ) {
    final allowPrint = access['allow_print'] == true;
    final allowDownload = access['allow_download'] == true;

    return Container(
      padding: EdgeInsets.all(isMobile ? 14 : 18),
      decoration: p.cardDecoration(),
      child: Wrap(
        spacing: 16,
        runSpacing: 14,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Left: Green Check + Title + Subtitle
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: p.greenSoft, shape: BoxShape.circle, border: Border.all(color: p.greenBorder)),
                child: Icon(Icons.check_rounded, color: p.green, size: 26),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(header['title']?.toString() ?? 'Examination Completed!',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: p.textPrimary)),
                    Text(header['subtitle']?.toString() ?? 'Your attempt has been submitted successfully.',
                        style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                  ],
                ),
              ),
            ],
          ),

          // Middle: Exam Name & Meta Chips
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(exam['title']?.toString() ?? 'Examination',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _metaBadge(p, Icons.school_outlined, exam['class_display']?.toString() ?? 'General'),
                  if ((exam['exam_date'] ?? '').toString().isNotEmpty)
                    _metaBadge(p, Icons.calendar_today_outlined, exam['exam_date'].toString()),
                  _metaBadge(p, Icons.timer_outlined, '${exam['duration_minutes'] ?? 0} Minutes'),
                  _metaBadge(p, Icons.verified_outlined, header['evaluation_status']?.toString() ?? 'Evaluated',
                      bg: p.purpleSoft, fg: p.purple),
                  _metaBadge(p, Icons.send_outlined, header['submission_type']?.toString() ?? 'Manual Submission',
                      bg: p.blueSoft, fg: p.blue),
                ],
              ),
            ],
          ),

          // Right: Print Review & Download PDF
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (allowPrint)
                OutlinedButton.icon(
                  onPressed: _downloadingPdf ? null : () => _downloadPdf(printMode: true),
                  icon: const Icon(Icons.print_outlined, size: 16),
                  label: const Text('Print Review'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.border),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              if (allowDownload)
                ElevatedButton.icon(
                  onPressed: _downloadingPdf ? null : () => _downloadPdf(),
                  icon: _downloadingPdf
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Download PDF'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metaBadge(ReviewPalette p, IconData icon, String text, {Color? bg, Color? fg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg ?? p.subtleBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg ?? p.textSecondary),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg ?? p.textSecondary)),
        ],
      ),
    );
  }

  Widget _buildKpiSummaryStrip(ReviewPalette p, Map<String, dynamic> s, double maxW) {
    final cols = maxW >= 1120 ? 6 : (maxW >= 720 ? 3 : 2);
    final availableW = (maxW - (ReviewPalette.isMobile(maxW) ? 24 : 48)).clamp(200.0, 1400.0);
    final cw = ((availableW - (12.0 * (cols - 1))) / cols).floorToDouble();

    final score = s['marks_obtained'];
    final totalMarks = s['total_marks'] ?? 100;
    final pct = (s['percentage'] as num?)?.toDouble();
    final isPass = s['is_pass'];

    final cards = [
      _kpiCard(
        p,
        icon: Icons.emoji_events_rounded,
        iconBg: p.amberSoft,
        iconCol: p.amber,
        label: 'Your Score',
        value: score != null ? '$score / $totalMarks' : 'Pending',
      ),
      _kpiCard(
        p,
        customLeading: SizedBox(
          width: 40,
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(
                value: pct != null ? (pct / 100).clamp(0.0, 1.0) : 0.0,
                strokeWidth: 4.5,
                backgroundColor: p.mutedBg,
                color: p.green,
              ),
              Text(pct != null ? '${pct.round()}%' : '—',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
            ],
          ),
        ),
        label: 'Percentage',
        value: pct != null ? '${pct.toStringAsFixed(2)}%' : 'N/A',
      ),
      _kpiCard(
        p,
        icon: Icons.check_rounded,
        iconBg: p.greenSoft,
        iconCol: p.green,
        label: 'Correct',
        value: '${s['correct_count'] ?? 0}',
      ),
      _kpiCard(
        p,
        icon: Icons.close_rounded,
        iconBg: p.redSoft,
        iconCol: p.red,
        label: 'Incorrect',
        value: '${s['incorrect_count'] ?? 0}',
      ),
      _kpiCard(
        p,
        icon: Icons.remove_rounded,
        iconBg: p.neutralSoft,
        iconCol: p.textSecondary,
        label: 'Not Attempted',
        value: '${s['unanswered_count'] ?? 0}',
      ),
      _kpiCard(
        p,
        icon: Icons.workspace_premium_rounded,
        iconBg: isPass == true ? p.greenSoft : (isPass == false ? p.redSoft : p.amberSoft),
        iconCol: isPass == true ? p.green : (isPass == false ? p.red : p.amber),
        label: 'Result',
        value: s['result_status']?.toString() ?? 'Pending',
        valueColor: isPass == true ? p.green : (isPass == false ? p.red : p.amber),
      ),
    ];

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: cards.map((c) => SizedBox(width: cw, child: c)).toList(),
    );
  }

  Widget _kpiCard(
    ReviewPalette p, {
    IconData? icon,
    Color? iconBg,
    Color? iconCol,
    Widget? customLeading,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: p.cardDecoration(),
      child: Row(
        children: [
          customLeading ??
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
                child: Icon(icon, color: iconCol, size: 20),
              ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11.5, color: p.textSecondary, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(value,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: valueColor ?? p.textPrimary)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryTabs(ReviewPalette p, bool isMobile) {
    final tabs = [
      (0, Icons.list_alt_rounded, 'Question Review'),
      (1, Icons.bar_chart_rounded, 'Summary & Analysis'),
      (2, Icons.layers_outlined, 'Topic Wise Performance'),
      (3, Icons.menu_book_rounded, 'Learning Resources'),
    ];

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: p.cardDecoration(radius: 14),
      child: isMobile
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: tabs.map((t) => _tabPill(p, t.$1, t.$2, t.$3, expand: false)).toList(),
              ),
            )
          : Row(
              children: tabs.map((t) => Expanded(child: _tabPill(p, t.$1, t.$2, t.$3, expand: true))).toList(),
            ),
    );
  }

  Widget _tabPill(ReviewPalette p, int idx, IconData icon, String label, {required bool expand}) {
    final active = _activeTab == idx;
    return InkWell(
      onTap: () => _switchTab(idx),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(horizontal: expand ? 10 : 14, vertical: 11),
        decoration: BoxDecoration(
          gradient: active ? LinearGradient(colors: [p.blue, p.blueDark]) : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: active ? Colors.white : p.textSecondary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : p.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
