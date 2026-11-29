import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:edu_shamiit_core/screens/exams/services/exams_api_service.dart';
import 'review_palette.dart';
import 'review_dialogs.dart';

/// Tab 4 — Learning Resources, AI Study Assistant & Personalized Study Plan (matches Screenshot #4)
class LearningResourcesTab extends StatefulWidget {
  final String examId;
  final Map<String, dynamic> reviewData;
  final String? initialTopic;
  final bool openPracticeOnMount;
  final VoidCallback onRefreshReview;

  const LearningResourcesTab({
    super.key,
    required this.examId,
    required this.reviewData,
    this.initialTopic,
    this.openPracticeOnMount = false,
    required this.onRefreshReview,
  });

  @override
  State<LearningResourcesTab> createState() => _LearningResourcesTabState();
}

class _LearningResourcesTabState extends State<LearningResourcesTab> {
  final _api = ExamsApiService.instance;
  String _selectedTopic = '';
  String _topicSearch = '';
  String _selectedCategoryTab = 'recommended';
  String _selectedDifficulty = 'all';
  String _selectedStatus = 'all';
  final Set<String> _checkedTypes = {};
  final _resSearchCtrl = TextEditingController();

  bool _loadingResources = true;
  List<Map<String, dynamic>> _resources = [];
  Map<String, dynamic> _typeCounts = {};
  int _practiceCount = 0;

  // Study Plan
  bool _loadingPlan = true;
  Map<String, dynamic> _studyPlan = {};

  // AI Study Assistant
  bool _loadingAi = true;
  bool _sendingAi = false;
  List<Map<String, dynamic>> _aiMessages = [];
  final _aiInputCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    final topics = _topics;
    _selectedTopic = widget.initialTopic?.isNotEmpty == true
        ? widget.initialTopic!
        : (topics.isNotEmpty ? topics.first['topic_name'].toString() : (widget.reviewData['exam']?['subject_name']?.toString() ?? 'General'));
    _loadAll();
    if (widget.openPracticeOnMount && _selectedTopic.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openPracticeQuiz();
      });
    }
  }

  @override
  void didUpdateWidget(covariant LearningResourcesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTopic != null && widget.initialTopic!.isNotEmpty && widget.initialTopic != oldWidget.initialTopic) {
      _selectedTopic = widget.initialTopic!;
      _loadResources();
    }
  }

  @override
  void dispose() {
    _resSearchCtrl.dispose();
    _aiInputCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _topics {
    final raw = widget.reviewData['topics'] as List? ?? [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Map<String, dynamic>? get _activeTopicObj {
    for (final t in _topics) {
      if (t['topic_name']?.toString() == _selectedTopic) return t;
    }
    return null;
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadResources(), _loadStudyPlan(), _loadAiHistory()]);
  }

  Future<void> _loadResources() async {
    setState(() => _loadingResources = true);
    final topicObj = _activeTopicObj;
    String? rType;
    if (_selectedCategoryTab != 'recommended' && _selectedCategoryTab != 'bookmarked') {
      rType = _selectedCategoryTab;
    } else if (_checkedTypes.length == 1) {
      rType = _checkedTypes.first;
    }

    final res = await _api.getReviewLearningResources(
      widget.examId,
      topicName: _selectedTopic,
      resourceType: rType,
      difficulty: _selectedDifficulty == 'all' ? null : _selectedDifficulty,
      status: _selectedStatus == 'all' ? null : _selectedStatus,
      bookmarkedOnly: _selectedCategoryTab == 'bookmarked',
      search: _resSearchCtrl.text.trim().isEmpty ? null : _resSearchCtrl.text.trim(),
      topicAccuracyPct: (topicObj?['accuracy_pct'] as num?)?.toDouble(),
    );
    if (mounted) {
      setState(() {
        _resources = (res['resources'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _typeCounts = Map<String, dynamic>.from(res['type_counts'] as Map? ?? {});
        _practiceCount = (res['practice_question_count'] as num?)?.toInt() ?? 0;
        _loadingResources = false;
      });
    }
  }

  Future<void> _loadStudyPlan({bool regenerate = false}) async {
    setState(() => _loadingPlan = true);
    final plan = await _api.getStudyPlan(widget.examId, regenerate: regenerate);
    if (mounted) {
      setState(() {
        _studyPlan = plan;
        _loadingPlan = false;
      });
    }
  }

  Future<void> _loadAiHistory() async {
    setState(() => _loadingAi = true);
    final hist = await _api.getStudyAssistantHistory(widget.examId);
    if (mounted) {
      setState(() {
        _aiMessages = (hist['messages'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loadingAi = false;
      });
    }
  }

  Future<void> _sendAiPrompt(String text) async {
    final msg = text.trim();
    if (msg.isEmpty || _sendingAi) return;
    _aiInputCtrl.clear();
    setState(() {
      _sendingAi = true;
      _aiMessages.add({'id': 'tmp-u', 'role': 'user', 'content': msg});
    });
    try {
      final res = await _api.sendStudyAssistantMessage(widget.examId, message: msg, topicName: _selectedTopic);
      if (mounted) {
        setState(() {
          if (res['message'] is Map) {
            _aiMessages.add(Map<String, dynamic>.from(res['message'] as Map));
          }
          _sendingAi = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sendingAi = false;
          _aiMessages.add({'id': 'err', 'role': 'assistant', 'content': 'Unable to answer right now: $e'});
        });
      }
    }
  }

  Future<void> _openPracticeQuiz() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => TopicPracticeQuizDialog(examId: widget.examId, topicName: _selectedTopic),
    );
    if (updated == true) {
      widget.onRefreshReview();
      _loadStudyPlan();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (w >= 1180) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 264, child: _buildLeftColumn(p)),
              const SizedBox(width: 16),
              Expanded(child: _buildCenterColumn(p, w)),
              const SizedBox(width: 16),
              SizedBox(width: 320, child: _buildRightColumn(p)),
            ],
          );
        }
        if (w >= 820) {
          return Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 250, child: _buildLeftColumn(p)),
                  const SizedBox(width: 16),
                  Expanded(child: _buildCenterColumn(p, w)),
                ],
              ),
              const SizedBox(height: 16),
              _buildRightColumn(p),
            ],
          );
        }
        return Column(
          children: [
            _buildLeftColumn(p),
            const SizedBox(height: 16),
            _buildCenterColumn(p, w),
            const SizedBox(height: 16),
            _buildRightColumn(p),
          ],
        );
      },
    );
  }

  // ── LEFT PANEL: TOPICS + RESOURCE FILTERS ──────────────────────────────────
  Widget _buildLeftColumn(ReviewPalette p) {
    final topics = _topics.where((t) {
      if (_topicSearch.trim().isEmpty) return true;
      return t['topic_name'].toString().toLowerCase().contains(_topicSearch.trim().toLowerCase());
    }).toList();

    final lookupTypes = ((widget.reviewData['lookups']?['LEARNING_RESOURCE_TYPE']) as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final filterTypes = lookupTypes.isNotEmpty
        ? lookupTypes.take(6).toList()
        : const [
            {'code': 'video', 'name': 'Video Lesson'},
            {'code': 'notes', 'name': 'Study Notes'},
            {'code': 'quiz', 'name': 'Practice Quiz'},
            {'code': 'worksheet', 'name': 'Worksheet'},
            {'code': 'interactive', 'name': 'Interactive'},
            {'code': 'simulation', 'name': 'Simulation'},
          ];

    final lookupDiffs = ((widget.reviewData['lookups']?['DIFFICULTY_LEVEL']) as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final diffItems = lookupDiffs.isNotEmpty
        ? lookupDiffs
        : const [
            {'code': 'basic', 'name': 'Basic'},
            {'code': 'intermediate', 'name': 'Intermediate'},
            {'code': 'advanced', 'name': 'Advanced'},
          ];

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.layers_rounded, size: 17, color: p.blue),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('Topics & Learning Progress',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: TextField(
                  onChanged: (v) => setState(() => _topicSearch = v),
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Filter topics...',
                    hintStyle: TextStyle(fontSize: 11.5, color: p.textSecondary),
                    prefixIcon: Icon(Icons.search, size: 15, color: p.textSecondary),
                    filled: true,
                    fillColor: p.subtleBg,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (topics.isEmpty)
                Text('No topics matched.', style: TextStyle(fontSize: 12, color: p.textSecondary))
              else
                ...topics.map((t) {
                  final nm = t['topic_name']?.toString() ?? '';
                  final acc = (t['accuracy_pct'] as num?)?.toDouble() ?? 0.0;
                  final isSel = nm == _selectedTopic;
                  final col = acc >= 75 ? p.green : (acc >= 60 ? p.amber : p.red);

                  return InkWell(
                    onTap: () {
                      setState(() => _selectedTopic = nm);
                      _loadResources();
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isSel ? p.blueSoft : p.subtleBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: isSel ? p.blue : p.border, width: isSel ? 1.5 : 1),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(isSel ? Icons.radio_button_checked : Icons.check_box_rounded,
                                  size: 15, color: isSel ? p.blue : col),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(nm,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: (acc / 100).clamp(0.0, 1.0),
                                    minHeight: 6,
                                    backgroundColor: p.mutedBg,
                                    color: col,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text('${acc.round()}% (${t['correct']}/${t['total_questions']})',
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(Icons.filter_alt_outlined, size: 17, color: p.blue),
                      const SizedBox(width: 6),
                      Text('Filters', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    ],
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _checkedTypes.clear();
                        _selectedDifficulty = 'all';
                        _selectedStatus = 'all';
                        _selectedCategoryTab = 'recommended';
                        _resSearchCtrl.clear();
                      });
                      _loadResources();
                    },
                    child: const Text('Reset', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              Text('Resource Type', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
              const SizedBox(height: 6),
              ...filterTypes.map((ft) {
                final code = ft['code'].toString();
                final cnt = _typeCounts[code] ?? 0;
                final checked = _checkedTypes.contains(code);
                return InkWell(
                  onTap: () {
                    setState(() {
                      if (checked) {
                        _checkedTypes.remove(code);
                      } else {
                        _checkedTypes.add(code);
                      }
                      _selectedCategoryTab = _checkedTypes.length == 1 ? _checkedTypes.first : 'recommended';
                    });
                    _loadResources();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            size: 17, color: checked ? p.blue : p.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(child: Text('${ft['name']} ($cnt)', style: TextStyle(fontSize: 12, color: p.textPrimary))),
                      ],
                    ),
                  ),
                );
              }),
              const Divider(height: 18),
              Text('Difficulty Level', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('All', style: TextStyle(fontSize: 11)),
                    selected: _selectedDifficulty == 'all',
                    onSelected: (_) {
                      setState(() => _selectedDifficulty = 'all');
                      _loadResources();
                    },
                  ),
                  ...diffItems.take(3).map((d) {
                    final code = d['code'].toString().toLowerCase();
                    return ChoiceChip(
                      label: Text(d['name'].toString(), style: const TextStyle(fontSize: 11)),
                      selected: _selectedDifficulty == code,
                      onSelected: (_) {
                        setState(() => _selectedDifficulty = code);
                        _loadResources();
                      },
                    );
                  }),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── CENTER PANEL: ACTION CARDS + RESOURCE CARDS + MORE YOU MAY LIKE ────────
  Widget _buildCenterColumn(ReviewPalette p, double maxW) {
    final topicObj = _activeTopicObj;
    final acc = (topicObj?['accuracy_pct'] as num?)?.toDouble();
    final perfLevel = topicObj?['performance_level']?.toString() ?? 'Topic Focus';
    final topics = _topics;

    final actionCards = [
      ('Watch & Learn', 'Video lessons with explanations', Icons.play_circle_fill_rounded, p.purple, 'video'),
      ('Read & Revise', 'Detailed notes & key points', Icons.description_rounded, p.blue, 'notes'),
      ('Practice More', 'Topic-wise quizzes & Qs', Icons.quiz_rounded, p.purple, 'practice'),
      ('Explore & Interact', 'Simulations & models', Icons.science_rounded, p.green, 'simulation'),
      ('Download', 'Notes, worksheets & more', Icons.download_rounded, p.amber, 'worksheet'),
    ];

    final tabs = [
      ('recommended', 'Recommended (${_resources.length})'),
      ('video', 'Videos (${_typeCounts['video'] ?? 0})'),
      ('notes', 'Notes (${_typeCounts['notes'] ?? 0})'),
      ('quiz', 'Quizzes (${_typeCounts['quiz'] ?? 0})'),
      ('worksheet', 'Worksheets (${_typeCounts['worksheet'] ?? 0})'),
      ('bookmarked', 'Bookmarked'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header + Topic Switcher
        Container(
          padding: const EdgeInsets.all(16),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(Icons.track_changes_rounded, size: 19, color: p.purple),
                      Text('Learning Resources for: $_selectedTopic',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
                      if (acc != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: acc >= 75 ? p.greenSoft : p.redSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text('$perfLevel (${acc.round()}%)',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: acc >= 75 ? p.green : p.red)),
                        ),
                    ],
                  ),
                  if (topics.isNotEmpty)
                    DropdownButton<String>(
                      value: topics.any((t) => t['topic_name'] == _selectedTopic)
                          ? _selectedTopic
                          : topics.first['topic_name'].toString(),
                      dropdownColor: p.cardBg,
                      underline: const SizedBox.shrink(),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                      items: topics
                          .map((t) => DropdownMenuItem<String>(
                                value: t['topic_name'].toString(),
                                child: Text(t['topic_name'].toString()),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _selectedTopic = v);
                          _loadResources();
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text('Personalized learning materials to strengthen your understanding and improve your performance.',
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
              const SizedBox(height: 14),
              // 5 Quick Action Cards
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: actionCards.map((ac) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: InkWell(
                        onTap: () {
                          if (ac.$5 == 'practice') {
                            _openPracticeQuiz();
                          } else {
                            setState(() => _selectedCategoryTab = ac.$5);
                            _loadResources();
                          }
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 148,
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: p.subtleBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: p.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(ac.$3, size: 20, color: ac.$4),
                              const SizedBox(height: 6),
                              Text(ac.$1, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                              const SizedBox(height: 2),
                              Text(ac.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Recommended Learning Resources Grid
        Container(
          padding: const EdgeInsets.all(16),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Recommended Learning Resources (${_resources.length})',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  SizedBox(
                    width: 210,
                    height: 34,
                    child: TextField(
                      controller: _resSearchCtrl,
                      onSubmitted: (_) => _loadResources(),
                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                      decoration: InputDecoration(
                        hintText: 'Search resources...',
                        prefixIcon: Icon(Icons.search, size: 15, color: p.textSecondary),
                        filled: true,
                        fillColor: p.subtleBg,
                        contentPadding: EdgeInsets.zero,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: tabs.map((t) {
                    final sel = _selectedCategoryTab == t.$1;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(t.$2, style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
                        selected: sel,
                        onSelected: (_) {
                          setState(() => _selectedCategoryTab = t.$1);
                          _loadResources();
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
              if (_loadingResources)
                const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              else if (_resources.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                  child: Column(
                    children: [
                      Icon(Icons.library_books_outlined, size: 38, color: p.textSecondary),
                      const SizedBox(height: 8),
                      Text(
                        'No learning resources are currently available for "$_selectedTopic". Check back later or explore related topics.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: p.textSecondary),
                      ),
                      if (_practiceCount > 0) ...[
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: _openPracticeQuiz,
                          icon: const Icon(Icons.quiz_rounded, size: 16),
                          label: const Text('Start Question Bank Practice'),
                          style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
                        ),
                      ],
                    ],
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, c) {
                    final cols = c.maxWidth >= 560 ? 2 : 1;
                    final cw = (c.maxWidth - 12.0 * (cols - 1)) / cols;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: _resources.map((r) => SizedBox(width: cw, child: _buildResourceCard(p, r))).toList(),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResourceCard(ReviewPalette p, Map<String, dynamic> r) {
    final rt = r['resource_type']?.toString() ?? 'notes';
    final isQuiz = r['source'] == 'practice_quiz';
    final status = r['status']?.toString() ?? 'not_started';
    final isBm = r['is_bookmarked'] == true;
    final IconData ic = rt == 'video'
        ? Icons.play_circle_fill_rounded
        : (rt == 'quiz' ? Icons.quiz_rounded : (rt == 'simulation' ? Icons.science_rounded : Icons.description_rounded));
    final Color badgeCol = rt == 'video' ? p.purple : (rt == 'quiz' ? p.blue : (rt == 'simulation' ? p.green : p.amber));

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.subtleBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: badgeCol.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                child: Icon(ic, color: badgeCol, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(rt.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: badgeCol)),
                    Text(r['title']?.toString() ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(isBm ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 18, color: p.blue),
                onPressed: () async {
                  final next = await _api.toggleLearningBookmark(
                    itemType: 'resource',
                    itemId: '${r['source']}:${r['id']}',
                    examId: widget.examId,
                    title: r['title']?.toString(),
                  );
                  setState(() => r['is_bookmarked'] = next);
                },
              ),
            ],
          ),
          if ((r['description'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(r['description'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.textSecondary)),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 6,
                children: [
                  Chip(label: Text(r['difficulty']?.toString() ?? 'Intermediate', style: const TextStyle(fontSize: 10.5)), visualDensity: VisualDensity.compact),
                  Chip(label: Text(r['duration_label']?.toString() ?? '', style: const TextStyle(fontSize: 10.5)), visualDensity: VisualDensity.compact),
                  if (status == 'completed')
                    Chip(
                      backgroundColor: p.greenSoft,
                      label: Text('Completed', style: TextStyle(fontSize: 10.5, color: p.green, fontWeight: FontWeight.w700)),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              ElevatedButton(
                onPressed: () {
                  if (isQuiz) {
                    _openPracticeQuiz();
                  } else {
                    showDialog(
                      context: context,
                      builder: (_) => ResourceViewerDialog(resource: r, onUpdated: _loadResources),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: Text(isQuiz ? 'Start Practice' : 'Open', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── RIGHT PANEL: AI STUDY ASSISTANT + PERSONALIZED STUDY PLAN ──────────────
  Widget _buildRightColumn(ReviewPalette p) {
    final quickPrompts = [
      'Explain $_selectedTopic simply',
      'Give me important points',
      'Explain my mistakes',
      'Create a short revision quiz',
      'Suggest a study plan',
    ];
    final tasks = (_studyPlan['tasks'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final totalTasks = (_studyPlan['total_activities'] as num?)?.toInt() ?? tasks.length;
    final doneTasks = (_studyPlan['completed_activities'] as num?)?.toInt() ?? 0;
    final planPct = totalTasks > 0 ? doneTasks / totalTasks : 0.0;

    return Column(
      children: [
        // AI Study Assistant Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: p.purple),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('AI Study Assistant', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: p.purpleSoft, borderRadius: BorderRadius.circular(8)),
                    child: Text('Beta', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: p.purple)),
                  ),
                  if (_aiMessages.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear Conversation',
                      icon: Icon(Icons.delete_sweep_outlined, size: 17, color: p.textSecondary),
                      onPressed: () async {
                        await _api.clearStudyAssistantHistory(widget.examId);
                        setState(() => _aiMessages.clear());
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                child: Text('How can I help you learn better about $_selectedTopic?',
                    style: TextStyle(fontSize: 12, color: p.textBody)),
              ),
              const SizedBox(height: 10),
              ...quickPrompts.map((qp) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: InkWell(
                      onTap: () => _sendAiPrompt(qp),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(color: p.subtleBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: p.border)),
                        child: Row(
                          children: [
                            Expanded(child: Text(qp, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.textPrimary))),
                            Icon(Icons.arrow_forward_rounded, size: 14, color: p.blue),
                          ],
                        ),
                      ),
                    ),
                  )),
              if (_loadingAi)
                const Padding(padding: EdgeInsets.all(10), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
              else if (_aiMessages.isNotEmpty) ...[
                const Divider(height: 16),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _aiMessages.length,
                    itemBuilder: (context, idx) {
                      final m = _aiMessages[idx];
                      final isUser = m['role'] == 'user';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isUser ? p.blueSoft : p.subtleBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isUser ? p.blueBorder : p.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            MarkdownBody(
                              data: m['content']?.toString() ?? '',
                              styleSheet: MarkdownStyleSheet(
                                p: TextStyle(fontSize: 12, color: p.textPrimary, height: 1.4),
                                listBullet: TextStyle(fontSize: 12, color: p.textPrimary),
                              ),
                            ),
                            if (!isUser && m['id'] != null && !m['id'].toString().startsWith('tmp')) ...[
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  InkWell(
                                    onTap: () {
                                      Clipboard.setData(ClipboardData(text: m['content']?.toString() ?? ''));
                                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied answer')));
                                    },
                                    child: Icon(Icons.copy_rounded, size: 14, color: p.textSecondary),
                                  ),
                                  const SizedBox(width: 10),
                                  InkWell(
                                    onTap: () => _api.submitStudyAssistantFeedback(m['id'].toString(), 'helpful'),
                                    child: Icon(Icons.thumb_up_alt_outlined, size: 14, color: p.green),
                                  ),
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () => _api.submitStudyAssistantFeedback(m['id'].toString(), 'not_helpful'),
                                    child: Icon(Icons.thumb_down_alt_outlined, size: 14, color: p.red),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _aiInputCtrl,
                      onSubmitted: _sendAiPrompt,
                      style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                      decoration: InputDecoration(
                        hintText: 'Ask anything about $_selectedTopic...',
                        hintStyle: TextStyle(fontSize: 11.5, color: p.textSecondary),
                        filled: true,
                        fillColor: p.subtleBg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sendingAi ? null : () => _sendAiPrompt(_aiInputCtrl.text),
                    icon: _sendingAi
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.send_rounded, size: 16),
                    style: IconButton.styleFrom(backgroundColor: p.purple, foregroundColor: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Your Personalized Study Plan Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.event_note_rounded, size: 18, color: p.blue),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('Your Personalized Study Plan',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  ),
                  IconButton(
                    tooltip: 'Add Personal Task',
                    icon: Icon(Icons.add_circle_outline_rounded, size: 18, color: p.blue),
                    onPressed: () => _showAddTaskDialog(p),
                  ),
                  IconButton(
                    tooltip: 'Regenerate Study Plan',
                    icon: Icon(Icons.refresh_rounded, size: 18, color: p.textSecondary),
                    onPressed: () => _loadStudyPlan(regenerate: true),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_loadingPlan)
                const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2)))
              else if (tasks.isEmpty)
                Text('No study tasks yet. Add a personal goal or regenerate.',
                    style: TextStyle(fontSize: 12, color: p.textSecondary))
              else ...[
                ...tasks.map((t) {
                  final done = t['status'] == 'completed';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                    decoration: BoxDecoration(
                      color: done ? p.greenSoft : p.subtleBg,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: done ? p.greenBorder : p.border),
                    ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: done,
                          onChanged: (val) async {
                            await _api.updateStudyPlanTask(
                              t['id'].toString(),
                              status: val == true ? 'completed' : 'pending',
                            );
                            _loadStudyPlan();
                          },
                          visualDensity: VisualDensity.compact,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${t['title']} (${t['estimated_minutes']} min)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.textPrimary,
                                  decoration: done ? TextDecoration.lineThrough : null,
                                ),
                              ),
                              if ((t['topic_name'] ?? '').toString().isNotEmpty)
                                Text(t['topic_name'].toString(), style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
                            ],
                          ),
                        ),
                        if (t['is_personal'] == true)
                          IconButton(
                            icon: Icon(Icons.close, size: 15, color: p.red),
                            onPressed: () async {
                              await _api.deleteStudyPlanTask(t['id'].toString());
                              _loadStudyPlan();
                            },
                          ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Plan Progress: ${(planPct * 100).round()}%',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text('$doneTasks of $totalTasks completed',
                        style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: planPct,
                    minHeight: 8,
                    backgroundColor: p.mutedBg,
                    color: p.green,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showAddTaskDialog(ReviewPalette p) async {
    final titleCtrl = TextEditingController();
    final minsCtrl = TextEditingController(text: '15');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.cardBg,
        title: Text('Add Personal Study Task', style: TextStyle(color: p.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Task Title', hintText: 'e.g., Revise Transport of Gases diagrams'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: minsCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Estimated Minutes'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (titleCtrl.text.trim().isEmpty) return;
              await _api.addStudyPlanTask(
                widget.examId,
                title: titleCtrl.text.trim(),
                topicName: _selectedTopic,
                estimatedMinutes: int.tryParse(minsCtrl.text.trim()) ?? 15,
              );
              if (ctx.mounted) Navigator.pop(ctx);
              _loadStudyPlan();
            },
            style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
            child: const Text('Add Task'),
          ),
        ],
      ),
    );
    titleCtrl.dispose();
    minsCtrl.dispose();
  }
}
