import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/screens/exams/services/exams_api_service.dart';
import 'review_palette.dart';

/// 1. Report Question Issue Dialog (wired to exam_question_issue_reports)
class ReportQuestionDialog extends StatefulWidget {
  final String examId;
  final Map<String, dynamic> question;
  final List<Map<String, dynamic>> issueTypes;
  const ReportQuestionDialog({
    super.key,
    required this.examId,
    required this.question,
    required this.issueTypes,
  });

  @override
  State<ReportQuestionDialog> createState() => _ReportQuestionDialogState();
}

class _ReportQuestionDialogState extends State<ReportQuestionDialog> {
  final _descCtrl = TextEditingController();
  late String _selectedType;
  bool _submitting = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _selectedType = widget.issueTypes.isNotEmpty
        ? (widget.issueTypes.first['code']?.toString() ?? 'incorrect_answer_key')
        : 'incorrect_answer_key';
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_descCtrl.text.trim().isEmpty) {
      setState(() => _err = 'Please describe the issue with this question.');
      return;
    }
    setState(() {
      _submitting = true;
      _err = null;
    });
    try {
      await ExamsApiService.instance.reportQuestionIssue(
        widget.examId,
        questionId: widget.question['id'].toString(),
        issueType: _selectedType,
        description: _descCtrl.text.trim(),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _err = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final items = widget.issueTypes.isNotEmpty
        ? widget.issueTypes
        : const [
            {'code': 'incorrect_answer_key', 'name': 'Incorrect Answer Key'},
            {'code': 'ambiguous_question', 'name': 'Ambiguous Question'},
            {'code': 'incorrect_explanation', 'name': 'Incorrect Explanation'},
            {'code': 'typographical_error', 'name': 'Typographical Error'},
            {'code': 'missing_diagram', 'name': 'Missing Diagram / Image'},
            {'code': 'other', 'name': 'Other Issue'},
          ];

    return AlertDialog(
      backgroundColor: p.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.border)),
      title: Row(
        children: [
          Icon(Icons.flag_rounded, color: p.amber, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Report Issue — Q${widget.question['number']}',
                style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Issue Category', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _selectedType,
                dropdownColor: p.cardBg,
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: p.subtleBg,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
                items: items
                    .map((it) => DropdownMenuItem<String>(
                          value: it['code'].toString(),
                          child: Text(it['name'].toString()),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _selectedType = v);
                },
              ),
              const SizedBox(height: 14),
              Text('Details for Examiner', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
              const SizedBox(height: 6),
              TextField(
                controller: _descCtrl,
                maxLines: 4,
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Explain why the answer key, wording, or explanation needs review...',
                  hintStyle: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  filled: true,
                  fillColor: p.subtleBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
              ),
              if (_err != null) ...[
                const SizedBox(height: 10),
                Text(_err!, style: TextStyle(color: p.red, fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send_rounded, size: 16),
          label: const Text('Submit Report'),
          style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
        ),
      ],
    );
  }
}

/// 2. Personal Revision Note Editor Dialog (student-scoped)
class StudentNoteDialog extends StatefulWidget {
  final String examId;
  final String? questionId;
  final String? topicName;
  final String? defaultTitle;
  const StudentNoteDialog({
    super.key,
    required this.examId,
    this.questionId,
    this.topicName,
    this.defaultTitle,
  });

  @override
  State<StudentNoteDialog> createState() => _StudentNoteDialogState();
}

class _StudentNoteDialogState extends State<StudentNoteDialog> {
  final _titleCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _saving = false;
  List<Map<String, dynamic>> _existing = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _titleCtrl.text = widget.defaultTitle ?? '';
    _loadNotes();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadNotes() async {
    final all = await ExamsApiService.instance.getStudentNotes(examId: widget.examId);
    final filtered = all.where((n) {
      if (widget.questionId != null) return n['question_id']?.toString() == widget.questionId;
      if (widget.topicName != null) return n['topic_name']?.toString() == widget.topicName;
      return true;
    }).toList();
    if (mounted) {
      setState(() {
        _existing = filtered;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_noteCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await ExamsApiService.instance.createStudentNote(
        examId: widget.examId,
        questionId: widget.questionId,
        topicName: widget.topicName,
        title: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
        noteText: _noteCtrl.text.trim(),
      );
      _noteCtrl.clear();
      await _loadNotes();
      if (mounted) setState(() => _saving = false);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    return AlertDialog(
      backgroundColor: p.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.border)),
      title: Row(
        children: [
          Icon(Icons.edit_note_rounded, color: p.blue, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(widget.defaultTitle ?? 'Personal Revision Notes',
                style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleCtrl,
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Note Title (Optional)',
                  labelStyle: TextStyle(color: p.textSecondary, fontSize: 12),
                  filled: true,
                  fillColor: p.subtleBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noteCtrl,
                maxLines: 3,
                style: TextStyle(color: p.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Write a personal formula, key takeaway, or mistake reminder...',
                  hintStyle: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  filled: true,
                  fillColor: p.subtleBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_rounded, size: 15),
                  label: Text(_saving ? 'Saving...' : 'Save Note'),
                  style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
                ),
              ),
              const Divider(height: 22),
              Text('Saved Notes (${_existing.length})',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
              const SizedBox(height: 8),
              if (_loading)
                const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2)))
              else if (_existing.isEmpty)
                Text('No personal notes saved yet.', style: TextStyle(fontSize: 12, color: p.textSecondary))
              else
                ..._existing.map((n) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: p.subtleBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if ((n['title'] ?? '').toString().isNotEmpty)
                                  Text(n['title'].toString(),
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                Text(n['note_text']?.toString() ?? '',
                                    style: TextStyle(fontSize: 12.5, color: p.textBody, height: 1.4)),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.delete_outline_rounded, size: 17, color: p.red),
                            onPressed: () async {
                              await ExamsApiService.instance.deleteStudentNote(n['id'].toString());
                              await _loadNotes();
                            },
                          ),
                        ],
                      ),
                    )),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Close')),
      ],
    );
  }
}

/// 3. Topic Practice Quiz Modal (powered by existing question_bank)
class TopicPracticeQuizDialog extends StatefulWidget {
  final String examId;
  final String topicName;
  const TopicPracticeQuizDialog({super.key, required this.examId, required this.topicName});

  @override
  State<TopicPracticeQuizDialog> createState() => _TopicPracticeQuizDialogState();
}

class _TopicPracticeQuizDialogState extends State<TopicPracticeQuizDialog> {
  int _qCount = 5;
  String _difficulty = 'mixed';
  bool _started = false;
  bool _loading = false;
  String? _error;

  String? _attemptId;
  List<Map<String, dynamic>> _questions = [];
  final Map<String, dynamic> _answers = {};
  int _curIdx = 0;
  Map<String, dynamic>? _result;

  Future<void> _startQuiz() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ExamsApiService.instance.startTopicPracticeQuiz(
        widget.examId,
        topicName: widget.topicName,
        questionCount: _qCount,
        difficulty: _difficulty,
      );
      if (mounted) {
        setState(() {
          _attemptId = res['attempt_id']?.toString();
          _questions = (res['questions'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _started = true;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitQuiz() async {
    if (_attemptId == null) return;
    setState(() => _loading = true);
    try {
      final res = await ExamsApiService.instance.submitTopicPracticeQuiz(_attemptId!, _answers);
      if (mounted) {
        setState(() {
          _result = res;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    return Dialog(
      backgroundColor: p.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: p.purpleSoft, borderRadius: BorderRadius.circular(10)),
                    child: Icon(Icons.quiz_rounded, color: p.purple, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Topic Practice Quiz', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        Text(widget.topicName, style: TextStyle(fontSize: 12, color: p.textSecondary)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context, _result != null), icon: Icon(Icons.close, color: p.textSecondary)),
                ],
              ),
              const Divider(height: 20),
              Expanded(child: _buildBody(p)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ReviewPalette p) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_result != null) {
      final items = (_result!['review_items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: p.greenSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.greenBorder)),
              child: Row(
                children: [
                  Icon(Icons.emoji_events_rounded, color: p.green, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Practice Completed — ${_result!['accuracy_pct']}% Accuracy',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        Text(
                          'Score: ${_result!['score']} / ${_result!['max_marks']}  •  Correct: ${_result!['correct_count']}  •  Incorrect: ${_result!['incorrect_count']}',
                          style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            ...items.map((item) {
              final ok = item['status'] == 'correct';
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.subtleBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: ok ? p.greenBorder : p.redBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Q${item['number']}. ${item['question_text']}',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
                    const SizedBox(height: 6),
                    Text('Your Answer: ${item['student_answer_display'] ?? 'Skipped'}',
                        style: TextStyle(fontSize: 12, color: ok ? p.green : p.red, fontWeight: FontWeight.w600)),
                    if (!ok)
                      Text('Correct Answer: ${item['correct_answer_display'] ?? ''}',
                          style: TextStyle(fontSize: 12, color: p.green, fontWeight: FontWeight.w600)),
                    if ((item['explanation'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(item['explanation'].toString(), style: TextStyle(fontSize: 12, color: p.textSecondary)),
                    ],
                  ],
                ),
              );
            }),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
                child: const Text('Done & Update Progress'),
              ),
            ),
          ],
        ),
      );
    }

    if (!_started) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Configure Your Practice Session', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
            const SizedBox(height: 12),
            Text('Number of Questions', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [5, 10, 20].map((cnt) {
                final sel = _qCount == cnt;
                return ChoiceChip(
                  label: Text('$cnt Questions'),
                  selected: sel,
                  onSelected: (_) => setState(() => _qCount = cnt),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text('Difficulty Focus', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                ('mixed', 'Mixed'),
                ('easy', 'Easy'),
                ('moderate', 'Moderate'),
                ('difficult', 'Difficult'),
              ].map((pair) {
                return ChoiceChip(
                  label: Text(pair.$2),
                  selected: _difficulty == pair.$1,
                  onSelected: (_) => setState(() => _difficulty = pair.$1),
                );
              }).toList(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: p.redSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.redBorder)),
                child: Text(_error!, style: TextStyle(color: p.red, fontSize: 12.5)),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _startQuiz,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Start Topic Practice'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final q = _questions[_curIdx];
    final qId = q['id'].toString();
    final opts = (q['options'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Question ${_curIdx + 1} of ${_questions.length}',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.blue)),
            Text('${q['marks']} Mark(s)', style: TextStyle(fontSize: 12, color: p.textSecondary)),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(q['question_text']?.toString() ?? '',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.textPrimary, height: 1.45)),
                const SizedBox(height: 14),
                if (opts.isNotEmpty)
                  ...opts.map((opt) {
                    final val = opt['value']?.toString() ?? opt['text']?.toString() ?? '';
                    final sel = _answers[qId]?.toString() == val;
                    return InkWell(
                      onTap: () => setState(() => _answers[qId] = val),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: sel ? p.blueSoft : p.subtleBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: sel ? p.blue : p.border, width: sel ? 1.5 : 1),
                        ),
                        child: Row(
                          children: [
                            Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: sel ? p.blue : p.textSecondary),
                            const SizedBox(width: 10),
                            Expanded(child: Text('${opt['label']}. ${opt['text']}', style: TextStyle(color: p.textPrimary, fontSize: 13.5))),
                          ],
                        ),
                      ),
                    );
                  })
                else
                  TextField(
                    onChanged: (v) => _answers[qId] = v,
                    decoration: InputDecoration(
                      hintText: 'Enter your answer...',
                      filled: true,
                      fillColor: p.subtleBg,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            OutlinedButton(
              onPressed: _curIdx > 0 ? () => setState(() => _curIdx--) : null,
              child: const Text('Previous'),
            ),
            if (_curIdx < _questions.length - 1)
              ElevatedButton(
                onPressed: () => setState(() => _curIdx++),
                style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
                child: const Text('Next'),
              )
            else
              ElevatedButton.icon(
                onPressed: _submitQuiz,
                icon: const Icon(Icons.check_circle_rounded, size: 16),
                label: const Text('Submit Practice'),
                style: ElevatedButton.styleFrom(backgroundColor: p.green, foregroundColor: Colors.white),
              ),
          ],
        ),
      ],
    );
  }
}

/// 4. Resource Detail & Interactive Progress Viewer Dialog
class ResourceViewerDialog extends StatefulWidget {
  final Map<String, dynamic> resource;
  final VoidCallback onUpdated;
  const ResourceViewerDialog({super.key, required this.resource, required this.onUpdated});

  @override
  State<ResourceViewerDialog> createState() => _ResourceViewerDialogState();
}

class _ResourceViewerDialogState extends State<ResourceViewerDialog> {
  late bool _bookmarked;
  late String _status;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _bookmarked = widget.resource['is_bookmarked'] == true;
    _status = widget.resource['status']?.toString() ?? 'not_started';
    _recordOpened();
  }

  Future<void> _recordOpened() async {
    if (_status == 'not_started') {
      await ExamsApiService.instance.updateResourceProgress(
        resourceSource: widget.resource['source']?.toString() ?? 'study_material',
        resourceId: widget.resource['id']?.toString() ?? '',
        topicName: widget.resource['topic_name']?.toString(),
        subjectName: widget.resource['subject_name']?.toString(),
        status: 'in_progress',
        progressPct: 25,
      );
      if (mounted) setState(() => _status = 'in_progress');
    }
  }

  Future<void> _markCompleted() async {
    setState(() => _saving = true);
    await ExamsApiService.instance.updateResourceProgress(
      resourceSource: widget.resource['source']?.toString() ?? 'study_material',
      resourceId: widget.resource['id']?.toString() ?? '',
      topicName: widget.resource['topic_name']?.toString(),
      subjectName: widget.resource['subject_name']?.toString(),
      status: 'completed',
      progressPct: 100,
    );
    widget.onUpdated();
    if (mounted) {
      setState(() {
        _status = 'completed';
        _saving = false;
      });
    }
  }

  Future<void> _toggleBookmark() async {
    final next = await ExamsApiService.instance.toggleLearningBookmark(
      itemType: 'resource',
      itemId: '${widget.resource['source']}:${widget.resource['id']}',
      title: widget.resource['title']?.toString(),
    );
    widget.onUpdated();
    if (mounted) setState(() => _bookmarked = next);
  }

  Future<void> _openExternal() async {
    final urlStr = widget.resource['url']?.toString() ?? '';
    if (urlStr.isEmpty) return;
    final uri = Uri.tryParse(urlStr);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final r = widget.resource;
    final fullContent = r['full_content']?.toString() ?? '';
    final url = r['url']?.toString() ?? '';

    return AlertDialog(
      backgroundColor: p.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
      title: Row(
        children: [
          Expanded(
            child: Text(r['title']?.toString() ?? 'Learning Resource',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
          ),
          IconButton(
            onPressed: _toggleBookmark,
            icon: Icon(_bookmarked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, color: p.blue),
            tooltip: 'Bookmark Resource',
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(label: Text((r['resource_type'] ?? 'notes').toString().toUpperCase())),
                  Chip(label: Text(r['difficulty']?.toString() ?? 'Intermediate')),
                  Chip(label: Text(r['duration_label']?.toString() ?? 'Self-paced')),
                  if (_status == 'completed')
                    Chip(
                      backgroundColor: p.greenSoft,
                      label: Text('Completed', style: TextStyle(color: p.green, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if ((r['description'] ?? '').toString().isNotEmpty)
                Text(r['description'].toString(), style: TextStyle(fontSize: 13.5, color: p.textBody, height: 1.5)),
              if (fullContent.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                  child: Text(fullContent, style: TextStyle(fontSize: 13, color: p.textPrimary, height: 1.55)),
                ),
              ],
              if (url.isNotEmpty) ...[
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _openExternal,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Open / Download Resource File'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        if (_status != 'completed')
          ElevatedButton.icon(
            onPressed: _saving ? null : _markCompleted,
            icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
            label: Text(_saving ? 'Saving...' : 'Mark Completed'),
            style: ElevatedButton.styleFrom(backgroundColor: p.green, foregroundColor: Colors.white),
          ),
      ],
    );
  }
}

/// 5. Teacher/Admin Review Visibility Policy & Question Issue Moderation Dialog
class ReviewPolicyDialog extends StatefulWidget {
  final String examId;
  final List<Map<String, dynamic>> policyOptions;
  const ReviewPolicyDialog({super.key, required this.examId, required this.policyOptions});

  @override
  State<ReviewPolicyDialog> createState() => _ReviewPolicyDialogState();
}

class _ReviewPolicyDialogState extends State<ReviewPolicyDialog> {
  bool _loading = true;
  bool _saving = false;
  String _policy = 'after_window_closes';
  final Map<String, bool> _vis = {
    'show_student_answer': true,
    'show_correct_answer': true,
    'show_explanation': true,
    'show_marks_awarded': true,
    'show_negative_marks': true,
    'show_teacher_remarks': true,
    'show_question_performance': true,
    'show_topic_performance': true,
    'show_answer_key': true,
    'allow_download': true,
    'allow_print': true,
  };
  List<Map<String, dynamic>> _reports = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ExamsApiService.instance.getExamReviewPolicy(widget.examId);
      final reps = await ExamsApiService.instance.getQuestionIssueReports(widget.examId);
      if (mounted) {
        setState(() {
          _policy = res['review_policy']?.toString() ?? 'after_window_closes';
          final cfg = res['review_visibility_config'];
          if (cfg is Map) {
            cfg.forEach((k, v) => _vis[k.toString()] = v == true);
          }
          _reports = reps;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save({bool? publishNow}) async {
    setState(() => _saving = true);
    try {
      await ExamsApiService.instance.updateExamReviewPolicy(
        widget.examId,
        reviewPolicy: _policy,
        visibilityConfig: _vis,
        publishNow: publishNow,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final policies = widget.policyOptions.isNotEmpty
        ? widget.policyOptions
        : const [
            {'code': 'immediate', 'name': 'Immediate After Submission'},
            {'code': 'after_window_closes', 'name': 'After Exam Window Closes'},
            {'code': 'after_evaluation', 'name': 'After Evaluation'},
            {'code': 'after_teacher_approval', 'name': 'After Teacher Approval'},
            {'code': 'restricted', 'name': 'Restricted (Score Only)'},
          ];

    return AlertDialog(
      backgroundColor: p.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border)),
      title: Text('Review Visibility Policy & Issue Reports',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 520),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Release Policy', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: policies.any((e) => e['code'] == _policy) ? _policy : policies.first['code'].toString(),
                      dropdownColor: p.cardBg,
                      style: TextStyle(color: p.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: p.subtleBg,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: policies
                          .map((e) => DropdownMenuItem<String>(value: e['code'].toString(), child: Text(e['name'].toString())))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _policy = v);
                      },
                    ),
                    const SizedBox(height: 14),
                    Text('Student Visibility Controls', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: _vis.keys.map((k) {
                        return FilterChip(
                          label: Text(k.replaceAll('_', ' '), style: const TextStyle(fontSize: 11.5)),
                          selected: _vis[k] ?? true,
                          onSelected: (v) => setState(() => _vis[k] = v),
                        );
                      }).toList(),
                    ),
                    const Divider(height: 24),
                    Text('Reported Question Issues (${_reports.length})',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
                    const SizedBox(height: 8),
                    if (_reports.isEmpty)
                      Text('No student question complaints reported.', style: TextStyle(fontSize: 12, color: p.textSecondary))
                    else
                      ..._reports.map((rep) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: p.subtleBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: p.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Q${rep['order_number']} • ${rep['student_name']}',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                    Chip(label: Text(rep['status'].toString().toUpperCase(), style: const TextStyle(fontSize: 10))),
                                  ],
                                ),
                                Text(rep['description']?.toString() ?? '', style: TextStyle(fontSize: 12, color: p.textBody)),
                                if (rep['status'] == 'open') ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton(
                                        onPressed: () async {
                                          await ExamsApiService.instance.resolveQuestionIssueReport(
                                            rep['id'].toString(),
                                            status: 'resolved',
                                            resolutionNotes: 'Reviewed and addressed by examiner.',
                                          );
                                          _load();
                                        },
                                        child: const Text('Mark Resolved'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          )),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        OutlinedButton(onPressed: _saving ? null : () => _save(publishNow: false), child: const Text('Save Policy')),
        ElevatedButton(
          onPressed: _saving ? null : () => _save(publishNow: true),
          style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
          child: const Text('Save & Publish Review'),
        ),
      ],
    );
  }
}
