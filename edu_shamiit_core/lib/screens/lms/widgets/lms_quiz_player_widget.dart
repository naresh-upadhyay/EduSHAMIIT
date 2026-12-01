import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/utils/math_formatter.dart';
import '../services/lms_api_service.dart';
import 'lms_palette.dart';

/// Embedded Course Quiz Workspace matching Screenshot 3 (`Quick Revision & Practice`),
/// backed strictly by EduSHAMIIT Examinations Engine (`exams`, `exam_questions`, `exam_submissions`).
class LmsQuizPlayerWidget extends StatefulWidget {
  final String courseId;
  final String topicId;
  final VoidCallback onAddNote;
  final VoidCallback onBookmark;
  final VoidCallback onCompleted;
  final VoidCallback onExitQuiz;

  const LmsQuizPlayerWidget({
    super.key,
    required this.courseId,
    required this.topicId,
    required this.onAddNote,
    required this.onBookmark,
    required this.onCompleted,
    required this.onExitQuiz,
  });

  @override
  State<LmsQuizPlayerWidget> createState() => _LmsQuizPlayerWidgetState();
}

class _LmsQuizPlayerWidgetState extends State<LmsQuizPlayerWidget> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _exam = {};
  List<Map<String, dynamic>> _questions = [];
  Map<String, dynamic>? _result;

  bool _started = false;
  bool _submitting = false;
  bool _isLocked = false;
  bool _canRetry = false;
  int _attemptsUsed = 0;
  int _maxAttempts = 1;
  int _currentIndex = 0;
  int _remainingSeconds = 600;
  int _elapsedSeconds = 0;
  Timer? _timer;

  final Map<String, dynamic> _answers = {};
  final Map<String, TextEditingController> _textCtrls = {};
  final Set<String> _flagged = {};

  void _disposeTextCtrls() {
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    _textCtrls.clear();
  }

  TextEditingController _ctrlForQuestion(String qid) {
    return _textCtrls.putIfAbsent(
      qid,
      () => TextEditingController(text: _answers[qid]?.toString() ?? ''),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadQuiz();
  }

  @override
  void didUpdateWidget(covariant LmsQuizPlayerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topicId != widget.topicId || oldWidget.courseId != widget.courseId) {
      _timer?.cancel();
      _started = false;
      _isLocked = false;
      _canRetry = false;
      _attemptsUsed = 0;
      _result = null;
      _answers.clear();
      _disposeTextCtrls();
      _flagged.clear();
      _loadQuiz();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _disposeTextCtrls();
    super.dispose();
  }

  Future<void> _loadQuiz() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _api.getTopicQuiz(widget.courseId, widget.topicId);
      if (!mounted) return;
      final exam = Map<String, dynamic>.from(res['exam'] as Map? ?? {});
      final qs = (res['questions'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final latestSub = res['latest_submission'];
      final maxAtt = ((res['max_attempts'] ?? exam['max_attempts'] ?? 1) as num).toInt().clamp(1, 99);
      final usedAtt = ((res['attempts_used'] ?? exam['attempts_used'] ?? (latestSub != null ? 1 : 0)) as num).toInt();
      final locked = res['is_locked'] == true;
      final canRetry = !locked && (res['can_retry'] == true || usedAtt < maxAtt);
      Map<String, dynamic>? restoredResult;

      if (latestSub is Map) {
        final eval = Map<String, dynamic>.from(latestSub['evaluation_details'] as Map? ?? {});
        final subAns = Map<String, dynamic>.from(latestSub['answers'] as Map? ?? {});
        _answers
          ..clear()
          ..addAll(subAns);

        List<Map<String, dynamic>> perQ = (eval['per_question'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (perQ.isEmpty && qs.isNotEmpty) {
          perQ = qs.map((q) {
            final qid = q['id'].toString();
            final sAns = subAns[qid];
            final cAns = q['correct_answer'] ?? q['model_answer'] ?? '';
            return {
              'question_id': qid,
              'question_text': q['question_text'],
              'question_type': q['question_type'],
              'student_answer': sAns,
              'status': sAns == null || sAns.toString().trim().isEmpty ? 'skipped' : 'submitted',
              'marks_awarded': 0,
              'max_marks': q['marks'] ?? 1,
              'correct_answer': cAns,
              'model_answer': q['model_answer'] ?? cAns,
              'explanation': q['explanation'] ?? '',
            };
          }).toList();
        }
        restoredResult = {
          'submission_id': latestSub['id'],
          'exam_id': exam['id'],
          'score': latestSub['score'] ?? 0,
          'total_marks': eval['total_marks'] ?? exam['total_marks'] ?? 100,
          'percentage': eval['percentage'] ?? 0,
          'passed': latestSub['is_pass'] == true,
          'is_locked': locked,
          'can_retry': canRetry,
          'attempts_used': usedAtt,
          'max_attempts': maxAtt,
          'show_correct_answers': exam['show_correct_answers'] != false,
          'xp_earned': eval['xp_earned'] ?? 0,
          'max_xp': eval['max_xp'] ?? exam['xp_reward'] ?? 150,
          'correct_count': eval['correct_count'] ?? 0,
          'incorrect_count': eval['incorrect_count'] ?? 0,
          'unanswered_count': eval['unanswered_count'] ?? 0,
          'per_question': perQ,
        };
      }

      setState(() {
        _exam = exam;
        _questions = qs;
        _isLocked = locked;
        _canRetry = canRetry;
        _attemptsUsed = usedAtt;
        _maxAttempts = maxAtt;
        _result = restoredResult;
        _remainingSeconds = ((exam['duration_minutes'] as num?)?.toInt() ?? 10) * 60;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _startQuiz() {
    setState(() {
      _started = true;
      _currentIndex = 0;
      _elapsedSeconds = 0;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsedSeconds++;
        if (_remainingSeconds > 0) {
          _remainingSeconds--;
        } else {
          _timer?.cancel();
          _submitQuiz(autoSubmit: true);
        }
      });
    });
  }

  void _retakeQuiz() {
    _timer?.cancel();
    _answers.clear();
    _disposeTextCtrls();
    _flagged.clear();
    setState(() {
      _result = null;
      _isLocked = false;
      _remainingSeconds = ((_exam['duration_minutes'] as num?)?.toInt() ?? 10) * 60;
      _started = true;
      _currentIndex = 0;
      _elapsedSeconds = 0;
    });
    _startQuiz();
  }

  Future<void> _submitQuiz({bool autoSubmit = false}) async {
    if (_submitting || _isLocked) return;
    _timer?.cancel();
    setState(() => _submitting = true);
    try {
      final res = await _api.submitTopicQuiz(
        widget.courseId,
        widget.topicId,
        answers: _answers,
        timeTakenSeconds: _elapsedSeconds,
      );
      if (!mounted) return;
      final used = ((res['attempts_used'] ?? (_attemptsUsed + 1)) as num).toInt();
      final maxA = ((res['max_attempts'] ?? _maxAttempts) as num).toInt();
      final locked = res['is_locked'] == true;
      setState(() {
        _result = res;
        _isLocked = locked;
        _attemptsUsed = used;
        _maxAttempts = maxA;
        _canRetry = !locked && (res['can_retry'] == true || used < maxA);
        _submitting = false;
      });
      widget.onCompleted();
      if (autoSubmit && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Time expired — quiz automatically submitted!')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading) {
      return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
        child: Column(
          children: [
            Icon(Icons.quiz_outlined, size: 42, color: p.danger),
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: p.text)),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: _loadQuiz, child: const Text('Retry')),
          ],
        ),
      );
    }

    if (_result != null) {
      return _buildResultSummary(p);
    }
    if (_isLocked) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Row(
          children: [
            Icon(Icons.lock_rounded, color: p.primary),
            const SizedBox(width: 10),
            Text('This quiz has been submitted and locked.', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }

    if (!_started) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: p.purple.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
              child: Text('Course Quiz', style: TextStyle(color: p.purple, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
            const SizedBox(height: 10),
            Text(_exam['title']?.toString() ?? 'Course Quiz', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 21)),
            const SizedBox(height: 6),
            Text(_exam['instructions']?.toString() ?? '', style: TextStyle(color: p.textMuted, fontSize: 13.5)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _InfoBadge(Icons.help_outline_rounded, '${_questions.length} Questions', p),
                _InfoBadge(Icons.schedule_rounded, '${_exam['duration_minutes'] ?? 10} Minutes', p),
                _InfoBadge(Icons.grade_rounded, 'Pass Marks: ${_exam['passing_marks'] ?? 20} / ${_exam['total_marks'] ?? 50}', p),
                _InfoBadge(Icons.star_rounded, '+${_exam['xp_reward'] ?? 150} XP on Completion', p),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _questions.isEmpty ? null : _startQuiz,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Start Quiz', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 12),
                OutlinedButton(onPressed: widget.onExitQuiz, child: const Text('Exit Quiz')),
              ],
            ),
          ],
        ),
      );
    }

    final q = _questions[_currentIndex];
    final qid = q['id'].toString();
    final qType = (q['question_type'] ?? 'mcq').toString().toLowerCase().trim();
    final rawOptions = (q['options'] as List? ?? []);
    final isMatchFollowing = qType == 'match_following' || qType == 'matching' || qType == 'match_the_following';
    final matchPairs = isMatchFollowing
        ? rawOptions.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
        : <Map<String, dynamic>>[];
    final options = isMatchFollowing
        ? <String>[]
        : rawOptions.map((e) => e.toString()).toList();
    final isMulti = qType == 'multi_select' && options.isNotEmpty;
    final isNumericOrFill = qType == 'numerical' || qType.contains('fill');
    final isSubjective = !isMatchFollowing &&
        (options.isEmpty ||
            ['subjective', 'short_answer', 'short', 'long_answer', 'long', 'essay', 'descriptive', 'numerical', 'fill_blank', 'fill_blanks'].contains(qType));
    final selected = _answers[qid]?.toString();
    final selectedMulti = (_answers[qid] is List)
        ? (_answers[qid] as List).map((e) => e.toString()).toSet()
        : <String>{};
    final qImg = LmsPalette.resolveUrl(q['image_url']?.toString());
    final isFlagged = _flagged.contains(qid);
    final allowBack = _exam['allow_back_navigation'] != false;
    final showTimer = _exam['show_timer'] != false;
    final negEnabled = _exam['negative_marking'] == true;
    final negMarks = ((q['negative_marks'] as num?)?.toDouble() ?? 0.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 780;
        final questionArea = Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: (allowBack && _currentIndex > 0) ? () => setState(() => _currentIndex--) : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Text('Question ${_currentIndex + 1} of ${_questions.length}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
                  IconButton(
                    onPressed: _currentIndex < _questions.length - 1 ? () => setState(() => _currentIndex++) : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: p.levelBg(q['difficulty']?.toString() ?? 'medium'), borderRadius: BorderRadius.circular(8)),
                    child: Text(q['difficulty']?.toString() ?? 'Medium', style: TextStyle(color: p.levelFg(q['difficulty']?.toString() ?? 'medium'), fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(8)),
                    child: Text('+${q['marks'] ?? 10} Marks', style: TextStyle(color: p.xpGold, fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                  if (negEnabled && negMarks > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                      child: Text('-$negMarks Neg', style: TextStyle(color: p.danger, fontSize: 11.5, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: (_currentIndex + 1) / _questions.length,
                  minHeight: 6,
                  backgroundColor: p.border,
                  valueColor: AlwaysStoppedAnimation(p.primary),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                MathFormatter.cleanMathExpressions(q['question_text']?.toString() ?? ''),
                style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700, height: 1.35),
              ),
              const SizedBox(height: 14),
              if (isMatchFollowing && matchPairs.isNotEmpty) ...[
                Builder(builder: (_) {
                  final curMap = (_answers[qid] is Map)
                      ? Map<String, String>.from((_answers[qid] as Map).map((k, v) => MapEntry(k.toString(), v.toString())))
                      : <String, String>{};
                  final rightChoices = matchPairs
                      .map((m) => (m['right'] ?? '').toString().trim())
                      .where((s) => s.isNotEmpty)
                      .toSet()
                      .toList()
                    ..sort();
                  return Column(
                    children: matchPairs.map((pair) {
                      final leftLbl = (pair['left'] ?? '').toString().trim();
                      final curPick = curMap[leftLbl];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: curPick != null ? p.primary : p.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: Text(
                                MathFormatter.cleanMathExpressions(leftLbl),
                                style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Icon(Icons.arrow_forward_rounded, size: 16, color: p.textMuted),
                            ),
                            Expanded(
                              flex: 6,
                              child: DropdownButtonFormField<String>(
                                key: ValueKey('qmatch_${qid}_${leftLbl}_${curPick ?? ''}'),
                                initialValue: rightChoices.contains(curPick) ? curPick : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: 'Select match...',
                                  border: OutlineInputBorder(),
                                ),
                                items: rightChoices
                                    .map((r) => DropdownMenuItem(value: r, child: Text(MathFormatter.cleanMathExpressions(r), overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                onChanged: (val) => setState(() {
                                  if (val != null) {
                                    curMap[leftLbl] = val;
                                    _answers[qid] = Map<String, String>.from(curMap);
                                  }
                                }),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  );
                }),
              ] else if (options.isNotEmpty && !isSubjective)
                ...List.generate(options.length, (i) {
                  final opt = options[i];
                  final letter = String.fromCharCode(65 + i);
                  final active = isMulti ? selectedMulti.contains(opt) : selected == opt;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: () => setState(() {
                        if (isMulti) {
                          final next = Set<String>.from(selectedMulti);
                          if (next.contains(opt)) {
                            next.remove(opt);
                          } else {
                            next.add(opt);
                          }
                          if (next.isEmpty) {
                            _answers.remove(qid);
                          } else {
                            _answers[qid] = next.toList();
                          }
                        } else {
                          _answers[qid] = opt;
                        }
                      }),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: active ? p.primary.withValues(alpha: 0.12) : p.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: active ? p.primary : p.border, width: active ? 1.6 : 1),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isMulti
                                  ? (active ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
                                  : (active ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
                              color: active ? p.primary : p.textMuted,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: Text('$letter. ${MathFormatter.cleanMathExpressions(opt)}', style: TextStyle(color: p.text, fontWeight: active ? FontWeight.w700 : FontWeight.w500, fontSize: 14))),
                          ],
                        ),
                      ),
                    ),
                  );
                })
              else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.surfaceAlt,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _answers.containsKey(qid) ? p.primary.withValues(alpha: 0.6) : p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(isNumericOrFill ? Icons.pin_outlined : Icons.edit_note_rounded, size: 17, color: p.primary),
                          const SizedBox(width: 6),
                          Text(
                            isNumericOrFill
                                ? 'Numerical / Fill-in-the-Blank Answer'
                                : 'Subjective / Descriptive Response',
                            style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 12),
                          ),
                          const Spacer(),
                          Text(
                            '${(_ctrlForQuestion(qid).text.trim().isEmpty ? 0 : _ctrlForQuestion(qid).text.trim().split(RegExp(r'\\s+')).length)} words',
                            style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: ValueKey('quiz_subj_$qid'),
                        controller: _ctrlForQuestion(qid),
                        minLines: isNumericOrFill ? 1 : 5,
                        maxLines: isNumericOrFill ? 1 : 10,
                        keyboardType: isNumericOrFill ? TextInputType.text : TextInputType.multiline,
                        style: TextStyle(color: p.text, fontSize: 14, height: 1.5),
                        decoration: InputDecoration(
                          hintText: isNumericOrFill
                              ? 'Enter exact numerical or short answer...'
                              : 'Write your detailed explanation cleanly (key points, formulas, examples)...',
                          hintStyle: TextStyle(color: p.textMuted, fontSize: 13),
                          filled: true,
                          fillColor: p.surface,
                          contentPadding: const EdgeInsets.all(14),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.border)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.border)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.primary, width: 1.6)),
                        ),
                        onChanged: (val) => setState(() {
                          if (val.trim().isEmpty) {
                            _answers.remove(qid);
                          } else {
                            _answers[qid] = val;
                          }
                        }),
                      ),
                    ],
                  ),
                ),
              ],
              if (qImg.isNotEmpty) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 170,
                    width: double.infinity,
                    child: Image.network(
                      qImg,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Center(child: Icon(Icons.broken_image_outlined, color: p.textMuted)),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => setState(() => isFlagged ? _flagged.remove(qid) : _flagged.add(qid)),
                        icon: Icon(isFlagged ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, size: 16, color: isFlagged ? p.warning : null),
                        label: Text(isFlagged ? 'Flagged' : 'Mark Review'),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.onAddNote,
                        icon: const Icon(Icons.note_add_outlined, size: 16),
                        label: const Text('Add Note'),
                      ),
                      if (_answers.containsKey(qid))
                        TextButton(
                          onPressed: () => setState(() {
                            _answers.remove(qid);
                            _textCtrls[qid]?.clear();
                          }),
                          child: const Text('Clear Answer'),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: (allowBack && _currentIndex > 0) ? () => setState(() => _currentIndex--) : null,
                        child: const Text('← Previous'),
                      ),
                      ElevatedButton(
                        onPressed: _currentIndex < _questions.length - 1 ? () => setState(() => _currentIndex++) : () => _submitQuiz(),
                        style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                        child: Text(_currentIndex < _questions.length - 1 ? 'Next →' : 'Submit Quiz'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final palettePanel = Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showTimer) ...[
                Row(
                  children: [
                    Icon(Icons.timer_outlined, color: p.primary, size: 22),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Time Remaining', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                        Text(LmsPalette.formatSecondsClock(_remainingSeconds), style: TextStyle(color: _remainingSeconds < 60 ? p.danger : p.text, fontWeight: FontWeight.w800, fontSize: 21)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              Text('Attempt ${_attemptsUsed + 1} of $_maxAttempts • Question Palette (${_answers.length} / ${_questions.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: List.generate(_questions.length, (i) {
                  final id = _questions[i]['id'].toString();
                  final ans = _answers.containsKey(id);
                  final cur = i == _currentIndex;
                  final flg = _flagged.contains(id);
                  final canNav = allowBack || i >= _currentIndex;
                  return InkWell(
                    onTap: canNav ? () => setState(() => _currentIndex = i) : null,
                    child: Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: ans ? p.success.withValues(alpha: 0.16) : (cur ? p.primary.withValues(alpha: 0.12) : p.surfaceAlt),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: cur ? p.primary : (flg ? p.warning : (ans ? p.success : p.border)), width: cur ? 2 : 1),
                      ),
                      child: Text('${i + 1}', style: TextStyle(color: cur ? p.primary : (canNav ? p.text : p.textMuted), fontWeight: FontWeight.w700, fontSize: 13)),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _submitting ? null : () => _submitQuiz(),
                  style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
                  icon: const Icon(Icons.send_rounded, size: 17),
                  label: Text(_submitting ? 'Submitting...' : 'Submit Quiz', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        );

        if (!wide) {
          return Column(children: [questionArea, const SizedBox(height: 12), palettePanel]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: questionArea),
            const SizedBox(width: 14),
            SizedBox(width: 245, child: palettePanel),
          ],
        );
      },
    );
  }

  Widget _buildResultSummary(LmsPalette p) {
    final res = _result!;
    final passed = res['passed'] == true;
    final examId = res['exam_id']?.toString() ?? '';
    final xpEarned = (res['xp_earned'] as num?)?.toInt() ?? 0;
    final maxXp = (res['max_xp'] as num?)?.toInt() ?? ((_exam['xp_reward'] as num?)?.toInt() ?? 150);
    final showAnswers = res['show_correct_answers'] != false && _exam['show_correct_answers'] != false;
    final locked = res['is_locked'] == true || _isLocked;
    final canRetry = !locked && (res['can_retry'] == true || _canRetry) && _attemptsUsed < _maxAttempts;
    final perQ = (res['per_question'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: passed
                    ? [p.success.withValues(alpha: 0.14), p.primary.withValues(alpha: 0.08)]
                    : [p.warning.withValues(alpha: 0.14), p.surfaceAlt],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: (passed ? p.success : p.warning).withValues(alpha: 0.35)),
            ),
            child: Wrap(
              spacing: 14,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: (passed ? p.success : p.warning).withValues(alpha: 0.2),
                  child: Icon(passed ? Icons.emoji_events_rounded : Icons.fact_check_rounded, color: passed ? p.success : p.warning, size: 28),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(passed ? 'Quiz Completed & Passed!' : (canRetry ? 'Attempt $_attemptsUsed of $_maxAttempts Submitted' : 'Quiz Submitted & Locked'), style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
                    const SizedBox(height: 3),
                    Text(
                      'Score: ${res['score']} / ${res['total_marks']} (${res['percentage']}%)  •  Correct: ${res['correct_count']}  •  Incorrect: ${res['incorrect_count']}  •  Skipped: ${res['unanswered_count'] ?? 0}',
                      style: TextStyle(color: p.textMuted, fontSize: 13),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.xpGold.withValues(alpha: 0.45))),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, color: p.xpGold, size: 17),
                      const SizedBox(width: 5),
                      Text('+$xpEarned / $maxXp XP Earned', style: TextStyle(color: p.xpGold, fontWeight: FontWeight.w800, fontSize: 12.5)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(locked ? Icons.lock_rounded : Icons.refresh_rounded, color: p.textMuted, size: 15),
                      const SizedBox(width: 5),
                      Text(
                        locked ? 'Locked (Attempts: $_attemptsUsed/$_maxAttempts)' : 'Attempts Remaining: ${_maxAttempts - _attemptsUsed}',
                        style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w700, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            showAnswers ? 'Question-by-Question Answer Key & Explanations' : 'Question Results Summary (Answer Key Hidden by Instructor Policy)',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5),
          ),
          const SizedBox(height: 10),
          ...List.generate(perQ.length, (i) {
            final pq = perQ[i];
            final st = (pq['status'] ?? 'skipped').toString().toLowerCase();
            final ok = st == 'correct';
            final partial = st == 'partial' || st == 'pending_evaluation' || st == 'pending_review';
            final statusColor = ok ? p.success : (partial ? p.warning : p.danger);
            final qMeta = i < _questions.length ? _questions[i] : const <String, dynamic>{};
            final qText = MathFormatter.cleanMathExpressions((pq['question_text'] ?? qMeta['question_text'] ?? '').toString());
            final rawAns = pq['student_answer'] ?? _answers[pq['question_id']?.toString()];
            final studentAnsRaw = rawAns is List
                ? rawAns.join(', ')
                : (rawAns is Map ? rawAns.entries.map((e) => '${e.key}=${e.value}').join('; ') : (rawAns?.toString().trim() ?? ''));
            final studentAns = MathFormatter.cleanMathExpressions(studentAnsRaw);
            final correctAns = MathFormatter.cleanMathExpressions((pq['correct_answer'] ?? qMeta['correct_answer'] ?? pq['model_answer'] ?? qMeta['model_answer'] ?? '').toString().trim());
            final expl = MathFormatter.cleanMathExpressions((pq['explanation'] ?? qMeta['explanation'] ?? '').toString().trim());
            final maxQMarks = pq['max_marks'] ?? qMeta['marks'] ?? 1;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: statusColor.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          'Q${i + 1} • ${ok ? 'Correct' : (st == 'pending_review' ? 'Pending Review' : (partial ? 'Partial' : (st == 'skipped' ? 'Skipped' : 'Incorrect')))}',
                          style: TextStyle(color: statusColor, fontWeight: FontWeight.w800, fontSize: 12),
                        ),
                      ),
                      const Spacer(),
                      Text('${pq['marks_awarded'] ?? 0} / $maxQMarks Marks', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 12)),
                    ],
                  ),
                  if (qText.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(qText, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 14, height: 1.4)),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your Answer: ${studentAns.isEmpty ? 'Not Answered' : studentAns}',
                          style: TextStyle(color: studentAns.isEmpty ? p.textMuted : statusColor, fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                        if (showAnswers) ...[
                          const SizedBox(height: 5),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(color: p.success.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(8), border: Border.all(color: p.success.withValues(alpha: 0.25))),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.check_circle_rounded, color: p.success, size: 16),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    'Correct / Model Answer: ${correctAns.isEmpty ? 'Refer to course notes & explanation' : correctAns}',
                                    style: TextStyle(color: p.success, fontWeight: FontWeight.w800, fontSize: 12.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (expl.isNotEmpty && showAnswers) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.lightbulb_outline_rounded, color: p.accent, size: 16),
                        const SizedBox(width: 6),
                        Expanded(child: Text(expl, style: TextStyle(color: p.textMuted, fontSize: 12.5, height: 1.4))),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (canRetry)
                ElevatedButton.icon(
                  onPressed: _retakeQuiz,
                  style: ElevatedButton.styleFrom(backgroundColor: p.warning, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
                  icon: const Icon(Icons.replay_rounded, size: 17),
                  label: Text('Retake Quiz (Attempt ${_attemptsUsed + 1}/$_maxAttempts)'),
                ),
              ElevatedButton.icon(
                onPressed: () {
                  final loc = GoRouterState.of(context).uri.path;
                  final base = loc.startsWith('/admin') ? '/admin/exams' : (loc.startsWith('/teacher') ? '/teacher/exams' : '/student/exams');
                  context.push('$base/review/$examId');
                },
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
                icon: const Icon(Icons.analytics_rounded, size: 17),
                label: const Text('Open Full Exam Review & Learning Analytics'),
              ),
              OutlinedButton.icon(
                onPressed: widget.onExitQuiz,
                icon: const Icon(Icons.arrow_back_rounded, size: 17),
                label: const Text('Back to Lesson Overview'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoBadge extends StatelessWidget {
  final IconData icon;
  final String text;
  final LmsPalette p;
  const _InfoBadge(this.icon, this.text, this.p);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: p.primary),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
