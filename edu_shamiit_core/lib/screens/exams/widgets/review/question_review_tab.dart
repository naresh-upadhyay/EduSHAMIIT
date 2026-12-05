import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/screens/exams/services/exams_api_service.dart';
import 'review_palette.dart';
import 'review_dialogs.dart';

/// Tab 1 — Question-by-Question Review (Desktop 2-col, Tablet/Mobile responsive)
class QuestionReviewTab extends StatefulWidget {
  final String examId;
  final Map<String, dynamic> reviewData;
  final String initialFilter;
  final String? initialTopicFilter;
  final int initialQuestionIndex;
  final int secondsUntilUnlock;
  final VoidCallback onRefreshReview;
  final void Function(String topicName) onViewTopic;
  final void Function(String topicName) onViewResources;

  const QuestionReviewTab({
    super.key,
    required this.examId,
    required this.reviewData,
    this.initialFilter = 'all',
    this.initialTopicFilter,
    this.initialQuestionIndex = 0,
    this.secondsUntilUnlock = 0,
    required this.onRefreshReview,
    required this.onViewTopic,
    required this.onViewResources,
  });

  @override
  State<QuestionReviewTab> createState() => _QuestionReviewTabState();
}

class _QuestionReviewTabState extends State<QuestionReviewTab> {
  late String _activeFilter;
  String? _topicFilter;
  int _selectedIndex = 0;
  bool _showExplanation = true;
  bool _showNavigatorMobile = false;

  @override
  void initState() {
    super.initState();
    _activeFilter = widget.initialFilter;
    _topicFilter = widget.initialTopicFilter;
    _selectedIndex = widget.initialQuestionIndex;
  }

  @override
  void didUpdateWidget(covariant QuestionReviewTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialFilter != widget.initialFilter || oldWidget.initialTopicFilter != widget.initialTopicFilter) {
      _activeFilter = widget.initialFilter;
      _topicFilter = widget.initialTopicFilter;
      _selectedIndex = 0;
    }
  }

  List<Map<String, dynamic>> get _allQuestions {
    final raw = widget.reviewData['questions'] as List? ?? [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  List<Map<String, dynamic>> get _filteredQuestions {
    return _allQuestions.where((q) {
      if (_topicFilter != null && _topicFilter!.isNotEmpty && q['topic']?.toString() != _topicFilter) {
        return false;
      }
      final st = q['status']?.toString() ?? 'skipped';
      switch (_activeFilter) {
        case 'correct':
          return st == 'correct';
        case 'incorrect':
          return st == 'incorrect';
        case 'skipped':
          return st == 'skipped';
        case 'partial':
          return st == 'partial';
        case 'flagged':
          return q['is_flagged'] == true;
        default:
          return true;
      }
    }).toList();
  }

  String _formatCountdown(int sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final access = Map<String, dynamic>.from(widget.reviewData['review_access'] as Map? ?? {});
    final canViewAnswers = access['can_view_answers'] == true;
    final allQs = _allQuestions;
    final filtered = _filteredQuestions;
    if (_selectedIndex >= filtered.length) {
      _selectedIndex = filtered.isEmpty ? 0 : filtered.length - 1;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 940;
        final isMobile = ReviewPalette.isMobile(constraints.maxWidth);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!canViewAnswers) _buildSecurityLockBanner(p, access),
            if (_topicFilter != null && _topicFilter!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Chip(
                      backgroundColor: p.blueSoft,
                      side: BorderSide(color: p.blueBorder),
                      label: Text('Topic Filter: $_topicFilter',
                          style: TextStyle(color: p.blue, fontWeight: FontWeight.w700, fontSize: 12)),
                      deleteIcon: Icon(Icons.close, size: 15, color: p.blue),
                      onDeleted: () => setState(() {
                        _topicFilter = null;
                        _selectedIndex = 0;
                      }),
                    ),
                  ],
                ),
              ),
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 272, child: _buildNavigatorCard(p, allQs, filtered)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: filtered.isEmpty
                        ? _buildEmptyFilterCard(p)
                        : _buildMainQuestionCard(p, filtered[_selectedIndex], filtered, access, isMobile),
                  ),
                ],
              )
            else ...[
              _buildCompactMobileNavHeader(p, allQs, filtered),
              if (_showNavigatorMobile) ...[
                const SizedBox(height: 10),
                _buildNavigatorCard(p, allQs, filtered),
              ],
              const SizedBox(height: 12),
              filtered.isEmpty
                  ? _buildEmptyFilterCard(p)
                  : _buildMainQuestionCard(p, filtered[_selectedIndex], filtered, access, isMobile),
            ],
          ],
        );
      },
    );
  }

  Widget _buildSecurityLockBanner(ReviewPalette p, Map<String, dynamic> access) {
    final lockReason = access['lock_reason']?.toString() ??
        'Answer keys and explanations are currently locked until the examination time window closes.';
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.amberBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: p.amber.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.lock_clock_rounded, color: p.amber, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Answer Key & Explanations Protected',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                const SizedBox(height: 3),
                Text(lockReason, style: TextStyle(fontSize: 12.5, color: p.textBody, height: 1.4)),
                if (widget.secondsUntilUnlock > 0) ...[
                  const SizedBox(height: 6),
                  Text('Unlocks automatically in: ${_formatCountdown(widget.secondsUntilUnlock)}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.amber)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: widget.onRefreshReview,
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text('Refresh'),
            style: OutlinedButton.styleFrom(foregroundColor: p.amber, side: BorderSide(color: p.amberBorder)),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactMobileNavHeader(
      ReviewPalette p, List<Map<String, dynamic>> allQs, List<Map<String, dynamic>> filtered) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: p.cardDecoration(),
      child: Row(
        children: [
          Expanded(
            child: Text('Questions (${allQs.length}) • Showing ${filtered.length}',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _showNavigatorMobile = !_showNavigatorMobile),
            icon: Icon(_showNavigatorMobile ? Icons.expand_less_rounded : Icons.grid_view_rounded, size: 18),
            label: Text(_showNavigatorMobile ? 'Hide Grid' : 'Question Grid'),
          ),
        ],
      ),
    );
  }

  Widget _buildNavigatorCard(
      ReviewPalette p, List<Map<String, dynamic>> allQs, List<Map<String, dynamic>> filtered) {
    final correctCnt = allQs.where((q) => q['status'] == 'correct').length;
    final incorrectCnt = allQs.where((q) => q['status'] == 'incorrect').length;
    final skippedCnt = allQs.where((q) => q['status'] == 'skipped').length;
    final partialCnt = allQs.where((q) => q['status'] == 'partial').length;
    final flaggedCnt = allQs.where((q) => q['is_flagged'] == true).length;

    final selectedQId = filtered.isNotEmpty ? filtered[_selectedIndex]['id'].toString() : null;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Questions (${allQs.length})',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _filterPill(p, 'all', 'All (${allQs.length})', p.blue),
              _filterPill(p, 'correct', 'Correct ($correctCnt)', p.green),
              _filterPill(p, 'incorrect', 'Incorrect ($incorrectCnt)', p.red),
              if (skippedCnt > 0) _filterPill(p, 'skipped', 'Skipped ($skippedCnt)', p.textSecondary),
              if (partialCnt > 0) _filterPill(p, 'partial', 'Partial ($partialCnt)', p.amber),
              if (flaggedCnt > 0) _filterPill(p, 'flagged', 'Flagged ($flaggedCnt)', p.blue),
            ],
          ),
          const SizedBox(height: 14),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 0.92,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, idx) {
              final q = filtered[idx];
              final st = q['status']?.toString() ?? 'skipped';
              final isFlag = q['is_flagged'] == true;
              final isSel = q['id'].toString() == selectedQId;

              final Color fg;
              final Color bg;
              final Color brd;
              final IconData icon;
              if (st == 'correct') {
                fg = p.green;
                bg = p.greenSoft;
                brd = isSel ? p.green : p.greenBorder;
                icon = Icons.check_circle_rounded;
              } else if (st == 'incorrect') {
                fg = p.red;
                bg = p.redSoft;
                brd = isSel ? p.red : p.redBorder;
                icon = Icons.cancel_rounded;
              } else if (st == 'partial') {
                fg = p.amber;
                bg = p.amberSoft;
                brd = isSel ? p.amber : p.amberBorder;
                icon = Icons.timelapse_rounded;
              } else {
                fg = isFlag ? p.blue : p.textSecondary;
                bg = isFlag ? p.blueSoft : p.neutralSoft;
                brd = isSel ? p.blue : p.border;
                icon = isFlag ? Icons.flag_rounded : Icons.remove_circle_outline_rounded;
              }

              return InkWell(
                onTap: () => setState(() {
                  _selectedIndex = idx;
                  _showNavigatorMobile = false;
                }),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: brd, width: isSel ? 2.2 : 1),
                    boxShadow: isSel ? [BoxShadow(color: brd.withValues(alpha: 0.25), blurRadius: 6)] : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${q['number']}',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary)),
                      const SizedBox(height: 2),
                      Icon(icon, size: 13, color: fg),
                    ],
                  ),
                ),
              );
            },
          ),
          const Divider(height: 22),
          _legendRow(p.green, Icons.check_circle_rounded, 'Correct Answer', p),
          const SizedBox(height: 6),
          _legendRow(p.red, Icons.cancel_rounded, 'Your Answer (Incorrect)', p),
          const SizedBox(height: 6),
          _legendRow(p.textSecondary, Icons.remove_circle_rounded, 'Not Attempted', p),
          if (partialCnt > 0) ...[
            const SizedBox(height: 6),
            _legendRow(p.amber, Icons.timelapse_rounded, 'Partially Correct', p),
          ],
          if (flaggedCnt > 0) ...[
            const SizedBox(height: 6),
            _legendRow(p.blue, Icons.flag_rounded, 'Flagged in Exam', p),
          ],
        ],
      ),
    );
  }

  Widget _filterPill(ReviewPalette p, String key, String label, Color accent) {
    final active = _activeFilter == key;
    return InkWell(
      onTap: () => setState(() {
        _activeFilter = key;
        _selectedIndex = 0;
      }),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? accent : accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? accent : accent.withValues(alpha: 0.3)),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : accent,
            )),
      ),
    );
  }

  Widget _legendRow(Color col, IconData icon, String label, ReviewPalette p) {
    return Row(
      children: [
        Icon(icon, size: 15, color: col),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: p.textSecondary, fontWeight: FontWeight.w500)),
        ),
      ],
    );
  }

  Widget _buildEmptyFilterCard(ReviewPalette p) {
    return Container(
      padding: const EdgeInsets.all(36),
      decoration: p.cardDecoration(),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.filter_list_off_rounded, size: 42, color: p.textSecondary),
            const SizedBox(height: 10),
            Text('No questions match the selected filter.',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() {
                _activeFilter = 'all';
                _topicFilter = null;
                _selectedIndex = 0;
              }),
              child: const Text('Show All Questions'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainQuestionCard(
    ReviewPalette p,
    Map<String, dynamic> q,
    List<Map<String, dynamic>> filtered,
    Map<String, dynamic> access,
    bool isMobile,
  ) {
    final st = q['status']?.toString() ?? 'skipped';
    final canViewAnswers = access['can_view_answers'] == true;
    final showExp = access['show_explanation'] == true;
    final showMarks = access['show_marks_awarded'] == true;
    final showFeedback = access['show_teacher_remarks'] == true;

    final Color stCol;
    final Color stBg;
    final Color stBrd;
    final String stLabel;
    final IconData stIcon;
    switch (st) {
      case 'correct':
        stCol = p.green;
        stBg = p.greenSoft;
        stBrd = p.greenBorder;
        stLabel = 'Correct';
        stIcon = Icons.check_circle_rounded;
        break;
      case 'incorrect':
        stCol = p.red;
        stBg = p.redSoft;
        stBrd = p.redBorder;
        stLabel = 'Incorrect';
        stIcon = Icons.cancel_rounded;
        break;
      case 'partial':
        stCol = p.amber;
        stBg = p.amberSoft;
        stBrd = p.amberBorder;
        stLabel = 'Partially Correct';
        stIcon = Icons.timelapse_rounded;
        break;
      case 'pending_evaluation':
        stCol = p.amber;
        stBg = p.amberSoft;
        stBrd = p.amberBorder;
        stLabel = 'Pending Evaluation';
        stIcon = Icons.hourglass_top_rounded;
        break;
      default:
        stCol = p.textSecondary;
        stBg = p.neutralSoft;
        stBrd = p.border;
        stLabel = 'Not Attempted';
        stIcon = Icons.remove_circle_outline_rounded;
    }

    final maxM = q['max_marks'] ?? 1;
    final obtM = q['marks_obtained'];
    final topic = q['topic']?.toString() ?? 'General';
    final diff = q['difficulty']?.toString() ?? 'Moderate';
    final timeSec = q['time_spent_sec'];
    final isBookmarked = q['is_bookmarked'] == true;
    final notes = (q['notes'] as List? ?? []).cast<dynamic>();

    return Container(
      padding: EdgeInsets.all(isMobile ? 14 : 20),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Question Nav + Marks + Status
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _circleNavBtn(p, Icons.chevron_left_rounded,
                      _selectedIndex > 0 ? () => setState(() => _selectedIndex--) : null),
                  const SizedBox(width: 10),
                  Text('Question ${_selectedIndex + 1} of ${filtered.length}',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(width: 10),
                  _circleNavBtn(p, Icons.chevron_right_rounded,
                      _selectedIndex < filtered.length - 1 ? () => setState(() => _selectedIndex++) : null),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showMarks)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: p.subtleBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: p.border),
                      ),
                      child: Text(
                        'Marks: ${obtM ?? '—'} / $maxM',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: stBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: stBrd),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(stIcon, size: 14, color: stCol),
                        const SizedBox(width: 5),
                        Text(stLabel, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: stCol)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Metadata & Quick Actions Row
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _metaChip(p, Icons.layers_outlined, topic),
              _metaChip(p, Icons.speed_rounded, diff),
              _metaChip(p, Icons.category_outlined, (q['question_type'] ?? 'mcq').toString().replaceAll('_', ' ').toUpperCase()),
              if (timeSec != null) _metaChip(p, Icons.timer_outlined, '${timeSec}s spent'),
              const SizedBox(width: 4),
              ActionChip(
                avatar: Icon(isBookmarked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 15, color: p.blue),
                label: Text(isBookmarked ? 'Bookmarked' : 'Bookmark', style: const TextStyle(fontSize: 11.5)),
                onPressed: () async {
                  final next = await ExamsApiService.instance.toggleLearningBookmark(
                    itemType: 'question',
                    itemId: q['id'].toString(),
                    examId: widget.examId,
                    title: 'Q${q['number']}: ${q['question_text']}',
                  );
                  setState(() => q['is_bookmarked'] = next);
                },
              ),
              ActionChip(
                avatar: Icon(Icons.edit_note_rounded, size: 15, color: p.purple),
                label: Text(notes.isEmpty ? 'Add Note' : 'Notes (${notes.length})', style: const TextStyle(fontSize: 11.5)),
                onPressed: () async {
                  await showDialog(
                    context: context,
                    builder: (_) => StudentNoteDialog(
                      examId: widget.examId,
                      questionId: q['id'].toString(),
                      topicName: topic,
                      defaultTitle: 'Q${q['number']} — $topic',
                    ),
                  );
                  widget.onRefreshReview();
                },
              ),
              ActionChip(
                avatar: Icon(Icons.flag_outlined, size: 15, color: p.amber),
                label: const Text('Report Issue', style: TextStyle(fontSize: 11.5)),
                onPressed: () async {
                  final issueTypes = ((widget.reviewData['lookups']?['QUESTION_ISSUE_TYPE']) as List? ?? [])
                      .map((e) => Map<String, dynamic>.from(e as Map))
                      .toList();
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (_) => ReportQuestionDialog(
                      examId: widget.examId,
                      question: q,
                      issueTypes: issueTypes,
                    ),
                  );
                  if (ok == true && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Issue report submitted to examination reviewers.')),
                    );
                  }
                },
              ),
            ],
          ),
          const Divider(height: 22),

          // Question Text & Image
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Q${q['number']}. ', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.blue)),
              Expanded(
                child: Text(q['question_text']?.toString() ?? '',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.5)),
              ),
            ],
          ),
          if (AppConfig.resolveUrl(q['image_url']?.toString()).isNotEmpty) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                AppConfig.resolveUrl(q['image_url']?.toString()),
                height: 180,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Answer Comparison Section (All Question Types)
          _buildAnswerComparison(p, q, access),

          // Teacher Feedback
          if (showFeedback && (q['teacher_feedback'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.purpleSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.purpleBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.rate_review_rounded, size: 16, color: p.purple),
                      const SizedBox(width: 6),
                      Text('Teacher Feedback', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.purple)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(q['teacher_feedback'].toString(), style: TextStyle(fontSize: 13, color: p.textPrimary, height: 1.45)),
                ],
              ),
            ),
          ],

          // Explanation Box (Matching Screenshot #1)
          if (canViewAnswers && showExp) ...[
            const SizedBox(height: 16),
            _buildExplanationSection(p, q, topic),
          ],

          const SizedBox(height: 20),
          // Bottom Navigation Buttons
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              children: [
                OutlinedButton.icon(
                  onPressed: _selectedIndex > 0 ? () => setState(() => _selectedIndex--) : null,
                  icon: const Icon(Icons.arrow_back_rounded, size: 16),
                  label: const Text('Previous Question'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.border),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _selectedIndex < filtered.length - 1 ? () => setState(() => _selectedIndex++) : null,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('Next Question'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnswerComparison(ReviewPalette p, Map<String, dynamic> q, Map<String, dynamic> access) {
    final qType = (q['question_type'] ?? 'mcq').toString().toLowerCase();
    final options = (q['options'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final showStudent = access['show_student_answer'] == true;
    final showCorrect = access['show_correct_answer'] == true;
    final studentAns = q['student_answer'];
    final studentDisp = q['student_answer_display']?.toString();
    final correctAns = q['correct_answer'];
    final correctDisp = q['correct_answer_display']?.toString();

    // MCQ / Single Select / True-False
    if (options.isNotEmpty && (qType == 'mcq' || qType == 'single_select' || qType == 'true_false' || qType == 'boolean')) {
      return Column(
        children: options.map((opt) {
          final lbl = opt['label']?.toString() ?? '';
          final txt = opt['text']?.toString() ?? '';
          final val = opt['value']?.toString() ?? txt;

          final isSelected = showStudent &&
              studentAns != null &&
              [lbl, txt, val].any((x) => x.trim().toLowerCase() == studentAns.toString().trim().toLowerCase());
          final isCorrect = showCorrect &&
              correctAns != null &&
              [lbl, txt, val].any((x) => x.trim().toLowerCase() == correctAns.toString().trim().toLowerCase());

          Color bg = p.cardBg;
          Color brd = p.border;
          Color txtCol = p.textPrimary;
          IconData? trail;
          Color? trailCol;

          if (isCorrect) {
            bg = p.greenSoft;
            brd = p.greenBorder;
            txtCol = p.green;
            trail = Icons.check_circle_rounded;
            trailCol = p.green;
          } else if (isSelected && !isCorrect) {
            bg = p.redSoft;
            brd = p.redBorder;
            txtCol = p.red;
            trail = Icons.cancel_rounded;
            trailCol = p.red;
          } else if (isSelected) {
            bg = p.blueSoft;
            brd = p.blueBorder;
          }

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: brd, width: (isCorrect || isSelected) ? 1.5 : 1),
            ),
            child: Row(
              children: [
                Icon(
                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 18,
                  color: isSelected ? (isCorrect ? p.green : (showCorrect ? p.red : p.blue)) : p.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    txt.isNotEmpty ? txt : lbl,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: (isCorrect || isSelected) ? FontWeight.w700 : FontWeight.w500,
                      color: txtCol,
                    ),
                  ),
                ),
                if (trail != null) Icon(trail, size: 20, color: trailCol),
              ],
            ),
          );
        }).toList(),
      );
    }

    // Multi-Select
    if (options.isNotEmpty && (qType == 'multi_select' || qType == 'multiple_choice')) {
      final selTokens = _parseTokenSet(studentAns);
      final corTokens = _parseTokenSet(correctAns);
      return Column(
        children: options.map((opt) {
          final lbl = opt['label']?.toString() ?? '';
          final txt = opt['text']?.toString() ?? '';
          final val = opt['value']?.toString() ?? txt;
          final isSel = showStudent && [lbl, txt, val].any((x) => selTokens.contains(x.trim().toLowerCase()));
          final isCor = showCorrect && [lbl, txt, val].any((x) => corTokens.contains(x.trim().toLowerCase()));

          Color bg = p.cardBg;
          Color brd = p.border;
          if (isSel && isCor) {
            bg = p.greenSoft;
            brd = p.greenBorder;
          } else if (isSel && !isCor && showCorrect) {
            bg = p.redSoft;
            brd = p.redBorder;
          } else if (!isSel && isCor) {
            bg = p.amberSoft;
            brd = p.amberBorder;
          }
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: brd)),
            child: Row(
              children: [
                Icon(isSel ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    size: 18, color: isSel ? p.blue : p.textSecondary),
                const SizedBox(width: 10),
                Expanded(child: Text('$lbl. $txt', style: TextStyle(fontSize: 13.5, color: p.textPrimary, fontWeight: FontWeight.w600))),
                if (isCor && isSel) Icon(Icons.check_circle_rounded, color: p.green, size: 18),
                if (isSel && !isCor && showCorrect) Icon(Icons.cancel_rounded, color: p.red, size: 18),
                if (!isSel && isCor)
                  Text('Missed Correct Option', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.amber)),
              ],
            ),
          );
        }).toList(),
      );
    }

    // Matching / Ordering / Numerical / Fill Blank / Coding / Subjective / Diagram
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showStudent)
          _textBoxBlock(
            p,
            title: qType == 'coding' ? 'Your Submitted Code' : 'Your Submitted Answer',
            content: _prettyAnswer(studentDisp ?? studentAns) ?? 'Not Attempted (Skipped)',
            bg: q['status'] == 'correct' ? p.greenSoft : (q['status'] == 'skipped' ? p.subtleBg : p.redSoft),
            brd: q['status'] == 'correct' ? p.greenBorder : (q['status'] == 'skipped' ? p.border : p.redBorder),
            monospace: qType == 'coding',
          ),
        if (showCorrect && (correctDisp != null || correctAns != null)) ...[
          const SizedBox(height: 10),
          _textBoxBlock(
            p,
            title: qType == 'subjective' || qType == 'long_answer' || qType == 'short_answer'
                ? 'Model / Reference Answer'
                : 'Expected Correct Answer${q['unit'] != null ? ' (${q['unit']})' : ''}${q['tolerance'] != null ? ' • Tolerance ±${q['tolerance']}' : ''}',
            content: _prettyAnswer(correctDisp ?? correctAns) ?? '',
            bg: p.greenSoft,
            brd: p.greenBorder,
          ),
        ],
      ],
    );
  }

  Set<String> _parseTokenSet(dynamic val) {
    if (val == null) return {};
    if (val is List) return val.map((e) => e.toString().trim().toLowerCase()).toSet();
    final s = val.toString().trim();
    if (s.startsWith('[')) {
      try {
        final decoded = jsonDecode(s);
        if (decoded is List) return decoded.map((e) => e.toString().trim().toLowerCase()).toSet();
      } catch (_) {}
    }
    return s.split(',').map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();
  }

  String? _prettyAnswer(dynamic val) {
    if (val == null) return null;
    if (val is Map) {
      if (val.containsKey('answer_text')) return val['answer_text']?.toString();
      if (val.containsKey('text')) return val['text']?.toString();
      return val.entries.map((e) => '${e.key} → ${e.value}').join('\n');
    }
    if (val is List) return val.join(' → ');
    final s = val.toString().trim();
    return s.isEmpty ? null : s;
  }

  Widget _textBoxBlock(ReviewPalette p,
      {required String title, required String content, required Color bg, required Color brd, bool monospace = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: brd)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textSecondary)),
          const SizedBox(height: 5),
          SelectableText(
            content,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
              height: 1.45,
              fontFamily: monospace ? 'monospace' : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExplanationSection(ReviewPalette p, Map<String, dynamic> q, String topic) {
    final exp = q['explanation']?.toString() ?? '';
    final formula = q['formula']?.toString() ?? '';
    final concept = q['important_concept']?.toString() ?? '';
    final mistake = q['common_mistake']?.toString() ?? '';
    final steps = (q['step_by_step_solution'] as List? ?? []).map((e) => e.toString()).toList();
    final hasAny = exp.isNotEmpty || formula.isNotEmpty || concept.isNotEmpty || mistake.isNotEmpty || steps.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _showExplanation = !_showExplanation),
                icon: Icon(_showExplanation ? Icons.visibility_off_outlined : Icons.lightbulb_outline_rounded, size: 17),
                label: Text(_showExplanation ? 'Hide Explanation' : 'Show Explanation'),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: () => widget.onViewTopic(topic),
                    icon: const Icon(Icons.layers_outlined, size: 16),
                    label: const Text('View Topic'),
                  ),
                  TextButton.icon(
                    onPressed: () => widget.onViewResources(topic),
                    icon: const Icon(Icons.menu_book_rounded, size: 16),
                    label: const Text('Related Resources'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_showExplanation)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: p.blueSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.blueBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.lightbulb_rounded, size: 18, color: p.blue),
                    const SizedBox(width: 8),
                    Text('Explanation', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.blue)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  hasAny
                      ? (exp.isNotEmpty ? exp : concept)
                      : 'Detailed written explanation has not been added by the instructor for this question yet. Use the AI Study Assistant or Learning Resources tab to explore $topic.',
                  style: TextStyle(fontSize: 13, color: p.textBody, height: 1.5),
                ),
                if (steps.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Step-by-Step Solution:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  const SizedBox(height: 4),
                  ...steps.asMap().entries.map((e) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text('${e.key + 1}. ${e.value}', style: TextStyle(fontSize: 12.5, color: p.textBody)),
                      )),
                ],
                if (formula.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Formula: $formula', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.purple)),
                ],
                if (mistake.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Common Mistake to Avoid: $mistake', style: TextStyle(fontSize: 12.5, color: p.amber, fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _circleNavBtn(ReviewPalette p, IconData icon, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: p.subtleBg,
          shape: BoxShape.circle,
          border: Border.all(color: p.border),
        ),
        child: Icon(icon, size: 18, color: onTap != null ? p.textPrimary : p.textSecondary.withValues(alpha: 0.35)),
      ),
    );
  }

  Widget _metaChip(ReviewPalette p, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: p.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: p.textSecondary),
          const SizedBox(width: 5),
          Flexible(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.textSecondary)),
          ),
        ],
      ),
    );
  }
}
