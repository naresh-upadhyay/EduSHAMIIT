import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_lesson_players.dart';
import '../widgets/lms_palette.dart';
import '../widgets/lms_player_bottom_tabs.dart';
import '../widgets/lms_quiz_player_widget.dart';

import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// Complete 3-Panel Responsive Course Learning Workspace matching
/// Screenshots 2 (Video + Overview), 3 (Quiz), and 4 (Text Reading).
class LmsCourseDetailScreen extends StatefulWidget {
  final String courseId;
  final String? initialTopicId;

  const LmsCourseDetailScreen({
    super.key,
    required this.courseId,
    this.initialTopicId,
  });

  @override
  State<LmsCourseDetailScreen> createState() => _LmsCourseDetailScreenState();
}

class _LmsCourseDetailScreenState extends State<LmsCourseDetailScreen> {
  final LmsApiService _api = LmsApiService.instance;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  bool _loading = true;
  bool _loadingLesson = false;
  String? _error;

  Map<String, dynamic> _course = {};
  List<Map<String, dynamic>> _chapters = [];
  List<Map<String, dynamic>> _resources = [];
  List<Map<String, dynamic>> _achievements = [];
  Map<String, dynamic>? _nextLesson;

  String? _activeTopicId;
  Map<String, dynamic> _lessonDetail = {};
  List<Map<String, dynamic>> _notes = [];
  List<Map<String, dynamic>> _discussions = [];
  int _bottomTab = 0;

  WebSocketChannel? _wsChannel;
  final ValueNotifier<int?> _seekVideoSec = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    _loadCourse(targetTopicId: widget.initialTopicId);
    _connectWebSocket();
  }

  Future<void> _connectWebSocket() async {
    try {
      final wsUrl = await LmsApiService.courseWebSocketUrlAsync(widget.courseId);
      if (!mounted) return;
      _wsChannel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _wsChannel!.stream.listen((msg) {
        try {
          final decoded = json.decode(msg.toString());
          if (decoded is Map && decoded['type'] == 'discussion_created') {
            _refreshDiscussions();
          }
        } catch (_) {}
      }, onError: (_) {});
    } catch (_) {}
  }

  @override
  void dispose() {
    _wsChannel?.sink.close();
    _seekVideoSec.dispose();
    super.dispose();
  }

  Future<void> _loadCourse({String? targetTopicId}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _api.getCourseDetail(widget.courseId);
      final course = Map<String, dynamic>.from(res['course'] as Map? ?? {});
      final chapters = (res['chapters'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final resources = (res['resources'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final achievements = (res['achievements'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final nextLesson = res['next_lesson'] is Map ? Map<String, dynamic>.from(res['next_lesson'] as Map) : null;

      String? firstTopicId = targetTopicId ?? _activeTopicId ?? course['last_topic_id']?.toString();
      if (firstTopicId == null || firstTopicId.isEmpty) {
        for (final ch in chapters) {
          final lessons = ch['lessons'] as List? ?? [];
          if (lessons.isNotEmpty) {
            firstTopicId = lessons.first['id'].toString();
            break;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _course = course;
        _chapters = chapters;
        _resources = resources;
        _achievements = achievements;
        _nextLesson = nextLesson;
        _activeTopicId = firstTopicId;
        _loading = false;
      });

      await Future.wait([
        if (firstTopicId != null) _loadLesson(firstTopicId),
        _refreshDiscussions(),
        _refreshNotes(),
      ]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _loadLesson(String topicId) async {
    setState(() {
      _loadingLesson = true;
      _activeTopicId = topicId;
    });
    try {
      final res = await _api.getLessonDetail(widget.courseId, topicId);
      if (!mounted) return;
      setState(() {
        _lessonDetail = res;
        _loadingLesson = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingLesson = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _refreshNotes() async {
    try {
      final list = await _api.getNotes(courseId: widget.courseId);
      if (mounted) setState(() => _notes = list);
    } catch (_) {}
  }

  Future<void> _refreshDiscussions() async {
    try {
      final list = await _api.getDiscussions(widget.courseId);
      if (mounted) setState(() => _discussions = list);
    } catch (_) {}
  }

  Future<void> _saveProgress({
    int positionSec = 0,
    int lastPage = 0,
    int lastSlide = 0,
    double scrollPct = 0,
    int timeDeltaSec = 0,
    bool markComplete = false,
  }) async {
    if (_activeTopicId == null) return;
    try {
      final res = await _api.saveLessonProgress(
        widget.courseId,
        _activeTopicId!,
        positionSec: positionSec,
        lastPage: lastPage,
        lastSlide: lastSlide,
        scrollPct: scrollPct,
        timeDeltaSec: timeDeltaSec,
        markComplete: markComplete,
      );
      final xpAwards = res['xp_awards'] as List? ?? [];
      if (markComplete && mounted) {
        final msg = xpAwards.isNotEmpty
            ? 'Lesson completed! XP awarded to your wallet.'
            : 'Lesson marked completed!';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        await _loadCourse(targetTopicId: _activeTopicId);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _toggleCourseBookmark() async {
    try {
      final res = await _api.toggleBookmark(
        itemId: widget.courseId,
        itemType: 'lms_course',
        title: _course['title']?.toString(),
      );
      if (!mounted) return;
      setState(() => _course['is_bookmarked'] = res['bookmarked'] == true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res['bookmarked'] == true ? 'Course bookmarked!' : 'Bookmark removed')),
      );
    } catch (_) {}
  }

  Future<void> _shareCourse() async {
    final shareUrl = '${Uri.base.origin}${GoRouterState.of(context).uri.path}';
    await Clipboard.setData(ClipboardData(text: shareUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Course link copied: $shareUrl')),
    );
  }

  Future<void> _openRatingDialog() async {
    double rating = ((_course['my_rating'] as num?)?.toDouble() ?? 5.0).clamp(1.0, 5.0);
    final revCtrl = TextEditingController();
    try {
      await showDialog(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (c, setSt) => AlertDialog(
            title: const Text('Rate This Course'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (i) {
                    final star = i + 1;
                    return IconButton(
                      onPressed: () => setSt(() => rating = star.toDouble()),
                      icon: Icon(star <= rating ? Icons.star_rounded : Icons.star_border_rounded, color: const Color(0xFFF59E0B), size: 30),
                    );
                  }),
                ),
                TextField(controller: revCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Optional feedback', border: OutlineInputBorder())),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  try {
                    await _api.rateCourse(widget.courseId, rating, review: revCtrl.text.trim());
                    if (ctx.mounted) Navigator.pop(ctx);
                    _loadCourse(targetTopicId: _activeTopicId);
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
                      );
                    }
                  }
                },
                child: const Text('Submit Rating'),
              ),
            ],
          ),
        ),
      );
    } finally {
      revCtrl.dispose();
    }
  }

  Future<void> _openReportIssueDialog() async {
    final descCtrl = TextEditingController();
    String issueType = 'content_error';
    try {
      await showDialog(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (c, setSt) => AlertDialog(
            title: const Text('Report Lesson / Video Issue'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('iss_$issueType'),
                  initialValue: issueType,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Issue Type', border: OutlineInputBorder()),
                  items: SystemLookupService.instance.cachedOptions('LMS_ISSUE_TYPE', platformMode: false, fallback: const [SystemLookupOption(code: 'video_playback', label: 'Video / Audio Playback Problem'), SystemLookupOption(code: 'content_error', label: 'Content / Explanation Error'), SystemLookupOption(code: 'missing_resource', label: 'Missing Resource or Diagram')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setSt(() => issueType = v ?? 'content_error'),
                ),
                const SizedBox(height: 10),
                TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Describe issue...', border: OutlineInputBorder())),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (descCtrl.text.trim().isEmpty) return;
                  try {
                    await _api.reportIssue(
                      courseId: widget.courseId,
                      topicId: _activeTopicId,
                      issueType: issueType,
                      description: descCtrl.text.trim(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Issue reported to faculty')));
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
                      );
                    }
                  }
                },
                child: const Text('Submit Report'),
              ),
            ],
          ),
        ),
      );
    } finally {
      descCtrl.dispose();
    }
  }

  Future<void> _openTimestampNoteDialog(Map<String, dynamic> lesson, int sec) async {
    final titleCtrl = TextEditingController(text: 'Note @ ${LmsPalette.formatSecondsClock(sec)}');
    final bodyCtrl = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Add Video Note @ ${LmsPalette.formatSecondsClock(sec)}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Note Title', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: bodyCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Your note...', border: OutlineInputBorder())),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save Note'),
            ),
          ],
        ),
      );
      if (ok == true) {
        await _api.createNote(
          courseId: widget.courseId,
          topicId: lesson['id']?.toString(),
          title: titleCtrl.text.trim().isEmpty ? 'Video Note @ ${LmsPalette.formatSecondsClock(sec)}' : titleCtrl.text.trim(),
          noteText: bodyCtrl.text.trim().isEmpty ? 'Note at ${LmsPalette.formatSecondsClock(sec)}' : bodyCtrl.text.trim(),
          videoTimestampSec: sec,
        );
        await _refreshNotes();
        if (mounted) setState(() => _bottomTab = 1);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    } finally {
      titleCtrl.dispose();
      bodyCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading) {
      return Scaffold(backgroundColor: p.bg, body: Center(child: CircularProgressIndicator(color: p.primary)));
    }
    if (_error != null) {
      return Scaffold(
        backgroundColor: p.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 48, color: p.danger),
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(onPressed: () => context.pop(), child: const Text('Back to LMS')),
                  const SizedBox(width: 8),
                  ElevatedButton(onPressed: _loadCourse, child: const Text('Retry')),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final lesson = Map<String, dynamic>.from(_lessonDetail['lesson'] as Map? ?? {});
    final progress = Map<String, dynamic>.from(_lessonDetail['progress'] as Map? ?? {});
    final ltype = (lesson['lesson_type']?.toString() ?? 'text').toLowerCase();
    final prevId = _lessonDetail['previous_lesson_id']?.toString();
    final nextId = _lessonDetail['next_lesson_id']?.toString();

    final curriculumSidebar = _buildCurriculumSidebar(p);
    final rightProgressPanel = _buildRightProgressPanel(p, lesson, progress);

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: p.bg,
      drawer: Drawer(
        backgroundColor: p.bg,
        child: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: curriculumSidebar)),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktopWide = constraints.maxWidth >= 1160;
          final isTablet = constraints.maxWidth >= 780 && !isDesktopWide;

          final centerColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_loadingLesson)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              else if (ltype == 'quiz')
                LmsQuizPlayerWidget(
                  courseId: widget.courseId,
                  topicId: lesson['id']?.toString() ?? _activeTopicId ?? '',
                  onAddNote: () => setState(() => _bottomTab = 1),
                  onBookmark: () => _api.toggleBookmark(itemId: lesson['id'].toString(), itemType: 'lms_lesson', title: lesson['title']?.toString()),
                  onCompleted: () => _loadCourse(targetTopicId: _activeTopicId),
                  onExitQuiz: () {
                    if (prevId != null) _loadLesson(prevId);
                  },
                )
              else if (ltype == 'video')
                LmsVideoLessonPlayer(
                  lesson: lesson,
                  progress: progress,
                  onSaveProgress: _saveProgress,
                  onBookmark: () async {
                    await _api.toggleBookmark(itemId: lesson['id'].toString(), itemType: 'lms_lesson', title: lesson['title']?.toString());
                    _loadLesson(lesson['id'].toString());
                  },
                  onAddTimestampNote: (sec) => _openTimestampNoteDialog(lesson, sec),
                  seekTrigger: _seekVideoSec,
                  onReportIssue: _openReportIssueDialog,
                  onPrevious: prevId != null ? () => _loadLesson(prevId) : null,
                  onNext: nextId != null ? () => _loadLesson(nextId) : null,
                )
              else if (ltype == 'text')
                LmsTextLessonPlayer(
                  lesson: lesson,
                  progress: progress,
                  onSaveProgress: _saveProgress,
                  onBookmark: () async {
                    await _api.toggleBookmark(itemId: lesson['id'].toString(), itemType: 'lms_lesson', title: lesson['title']?.toString());
                    _loadLesson(lesson['id'].toString());
                  },
                  onHighlightOrNote: ({highlightText, sectionAnchor}) async {
                    await _api.createNote(
                      courseId: widget.courseId,
                      topicId: lesson['id']?.toString(),
                      title: sectionAnchor ?? 'Highlighted Concept',
                      highlightText: highlightText,
                      noteText: highlightText ?? 'Highlighted important takeaway',
                      sectionAnchor: sectionAnchor,
                    );
                    await _refreshNotes();
                    setState(() => _bottomTab = 1);
                  },
                  onDownloadPdf: _resources.isNotEmpty
                      ? () {
                          final r = _resources.first;
                          _api.downloadResourceFile(LmsPalette.resolveUrl(r['file_url']?.toString()), r['file_name']?.toString() ?? 'notes.pdf');
                        }
                      : null,
                  onPrevious: prevId != null ? () => _loadLesson(prevId) : null,
                  onNext: nextId != null ? () => _loadLesson(nextId) : null,
                )
              else
                LmsPdfOrSlideOrAudioPlayer(
                  lesson: lesson,
                  progress: progress,
                  onSaveProgress: _saveProgress,
                  onDownload: () {
                    final url = LmsPalette.resolveUrl(lesson['media_url']?.toString());
                    if (url.isNotEmpty) _api.downloadResourceFile(url, '${lesson['title']}.pdf');
                  },
                ),
              const SizedBox(height: 16),
              if (ltype != 'quiz')
                LmsPlayerBottomTabs(
                  courseId: widget.courseId,
                  course: _course,
                  lesson: lesson,
                  resources: _resources,
                  notes: _notes,
                  discussions: _discussions,
                  activeTabIndex: _bottomTab,
                  onTabChanged: (t) => setState(() => _bottomTab = t),
                  onRefreshNotes: _refreshNotes,
                  onRefreshDiscussions: _refreshDiscussions,
                  onJumpToTimestamp: (sec) {
                    _seekVideoSec.value = sec;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Seeking to ${LmsPalette.formatSecondsClock(sec)}')),
                    );
                  },
                ),
            ],
          );

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Breadcrumb + Responsive Drawer Trigger
                Row(
                  children: [
                    if (!isDesktopWide)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: OutlinedButton.icon(
                          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                          icon: const Icon(Icons.menu_open_rounded, size: 18),
                          label: Text('Curriculum (${_course['completed_lessons'] ?? 0}/${_course['total_lessons'] ?? 0})'),
                        ),
                      ),
                    IconButton(
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                          return;
                        }
                        String loc = '';
                        try {
                          loc = GoRouterState.of(context).uri.path;
                        } catch (_) {}
                        final target = loc.startsWith('/platform')
                            ? '/platform/lms'
                            : loc.startsWith('/admin')
                                ? '/admin/lms'
                                : loc.startsWith('/teacher')
                                    ? '/teacher/lms'
                                    : (ApiService.isPlatformMode ? '/platform/lms' : '/student/lms');
                        context.go(target);
                      },
                      icon: Icon(Icons.arrow_back_rounded, color: p.text),
                      tooltip: 'Back to LMS',
                    ),
                    Expanded(
                      child: Text(
                        'LMS  >  Courses  >  ${_course['title'] ?? ''}${lesson['title'] != null ? '  >  ${lesson['title']}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textMuted, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildCourseHeaderCard(p),
                const SizedBox(height: 16),
                if (isDesktopWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 274, child: curriculumSidebar),
                      const SizedBox(width: 16),
                      Expanded(child: centerColumn),
                      const SizedBox(width: 16),
                      SizedBox(width: 274, child: rightProgressPanel),
                    ],
                  )
                else if (isTablet)
                  Column(
                    children: [
                      centerColumn,
                      const SizedBox(height: 16),
                      rightProgressPanel,
                    ],
                  )
                else
                  Column(
                    children: [
                      centerColumn,
                      const SizedBox(height: 16),
                      rightProgressPanel,
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCourseHeaderCard(LmsPalette p) {
    final diff = _course['difficulty_level']?.toString() ?? 'basic';
    final bookmarked = _course['is_bookmarked'] == true;
    final xpAvail = (_course['xp_available'] as num?)?.toInt() ?? 600;
    final thumbUrl = LmsPalette.resolveUrl(_course['thumbnail_url']?.toString());

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
      child: Wrap(
        spacing: 14,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 82,
                  height: 54,
                  child: thumbUrl.isNotEmpty
                      ? Image.network(thumbUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: p.primary.withValues(alpha: 0.12)))
                      : Container(color: p.primary.withValues(alpha: 0.12)),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_course['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
                          child: Text(_course['subject_name']?.toString() ?? 'Subject', style: TextStyle(color: p.primary, fontSize: 11.5, fontWeight: FontWeight.w700)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: p.levelBg(diff), borderRadius: BorderRadius.circular(6)),
                          child: Text(
                            diff.isEmpty ? 'Basic' : '${diff[0].toUpperCase()}${diff.substring(1)}',
                            style: TextStyle(color: p.levelFg(diff), fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text('${_course['total_lessons'] ?? 0} Lessons', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
                        Text(LmsPalette.formatMinutes((_course['estimated_duration_minutes'] as num?)?.toInt() ?? 60), style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
                        InkWell(
                          onTap: _course['enable_ratings'] == false ? null : _openRatingDialog,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 16),
                              const SizedBox(width: 3),
                              Text('${_course['rating_avg'] ?? 4.8} (${_course['rating_count'] ?? 0})', style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_course['allow_bookmarks'] != false) ...[
                OutlinedButton.icon(
                  onPressed: _toggleCourseBookmark,
                  icon: Icon(bookmarked ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, size: 17, color: bookmarked ? p.xpGold : null),
                  label: Text(bookmarked ? 'Bookmarked' : 'Add to Bookmark'),
                ),
                const SizedBox(width: 8),
              ],
              IconButton(
                onPressed: _shareCourse,
                style: IconButton.styleFrom(side: BorderSide(color: p.border)),
                icon: const Icon(Icons.share_rounded, size: 18),
                tooltip: 'Share Course',
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.xpGold.withValues(alpha: 0.35))),
                child: Row(
                  children: [
                    Icon(Icons.star_rounded, color: p.xpGold, size: 18),
                    const SizedBox(width: 6),
                    Text('Up to $xpAvail XP', style: TextStyle(color: p.isDark ? p.xpGold : const Color(0xFF6D28D9), fontWeight: FontWeight.w800, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCurriculumSidebar(LmsPalette p) {
    final pct = (_course['completion_pct'] as num?)?.toDouble() ?? 0;
    final done = (_course['completed_lessons'] as num?)?.toInt() ?? 0;
    final total = (_course['total_lessons'] as num?)?.toInt() ?? 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Course Content', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
          const SizedBox(height: 2),
          Text('$total Lessons • ${LmsPalette.formatMinutes((_course['estimated_duration_minutes'] as num?)?.toInt() ?? 60)}', style: TextStyle(color: p.textMuted, fontSize: 12)),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: pct / 100.0, minHeight: 7, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(p.success)),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('$done of $total completed', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
              Text('${pct.round()}%', style: TextStyle(color: p.text, fontSize: 11.5, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 12),
          ..._chapters.map((ch) {
            final lessons = (ch['lessons'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
            return ExpansionTile(
              initiallyExpanded: true,
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(ch['title']?.toString() ?? 'Module', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
              children: lessons.map((l) {
                final id = l['id'].toString();
                final active = id == _activeTopicId;
                final completed = l['completed'] == true;
                final locked = l['is_locked'] == true;
                final ltype = (l['lesson_type']?.toString() ?? 'text').toUpperCase();
                final mins = (l['duration_minutes'] as num?)?.toInt() ?? 10;
                final xp = (l['xp_reward'] as num?)?.toInt() ?? 50;

                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: active ? p.primary.withValues(alpha: 0.12) : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                    border: active ? Border.all(color: p.primary.withValues(alpha: 0.4)) : null,
                  ),
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    leading: CircleAvatar(
                      radius: 13,
                      backgroundColor: completed ? p.success : (active ? p.primary : p.border),
                      child: Icon(
                        completed ? Icons.check_rounded : (locked ? Icons.lock_outline_rounded : Icons.play_arrow_rounded),
                        color: completed || active ? Colors.white : p.textMuted,
                        size: 15,
                      ),
                    ),
                    title: Text(
                      l['title']?.toString() ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: locked ? p.textMuted : p.text, fontWeight: active ? FontWeight.w800 : FontWeight.w600, fontSize: 12.5),
                    ),
                    subtitle: Text('$ltype • $mins min • +$xp XP', style: TextStyle(color: p.textMuted, fontSize: 11)),
                    onTap: locked
                        ? () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Complete the previous lesson to unlock this lesson')))
                        : () {
                            _loadLesson(id);
                            if (_scaffoldKey.currentState?.isDrawerOpen == true) Navigator.pop(context);
                          },
                  ),
                );
              }).toList(),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildRightProgressPanel(LmsPalette p, Map<String, dynamic> lesson, Map<String, dynamic> progress) {
    final pct = (_course['completion_pct'] as num?)?.toDouble() ?? 0;
    final done = (_course['completed_lessons'] as num?)?.toInt() ?? 0;
    final total = (_course['total_lessons'] as num?)?.toInt() ?? 0;
    final xpEarned = (_course['xp_earned'] as num?)?.toInt() ?? 0;
    final xpAvail = (_course['xp_available'] as num?)?.toInt() ?? 600;

    return Column(
      children: [
        // Course Progress Card matching Screenshot 2
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('My Progress in this Course', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 62,
                    height: 62,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CircularProgressIndicator(value: pct / 100.0, strokeWidth: 7, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(p.primary)),
                        Text('${pct.round()}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('$done of $total lessons completed', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(12)),
                child: Row(
                  children: [
                    Icon(Icons.star_rounded, color: p.xpGold, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'You earned $xpEarned XP so far!\nComplete course for up to $xpAvail XP.',
                        style: TextStyle(color: p.isDark ? p.xpGold : const Color(0xFF92400E), fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_achievements.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Achievement', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                const SizedBox(height: 8),
                ..._achievements.map((a) {
                  final unlocked = a['unlocked'] == true;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: CircleAvatar(
                      backgroundColor: unlocked ? p.xpBg : p.surfaceAlt,
                      child: Icon(Icons.emoji_events_rounded, color: unlocked ? p.xpGold : p.textMuted, size: 19),
                    ),
                    title: Text(a['name']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                    subtitle: Text(a['criteria']?.toString() ?? '', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    trailing: Icon(unlocked ? Icons.check_circle_rounded : Icons.lock_outline_rounded, color: unlocked ? p.success : p.textMuted, size: 18),
                  );
                }),
              ],
            ),
          ),
        ],
        Builder(
          builder: (context) {
            final sequentialNext = _lessonDetail['next_lesson'] is Map
                ? Map<String, dynamic>.from(_lessonDetail['next_lesson'] as Map)
                : (_lessonDetail.isEmpty ? _nextLesson : null);
            if (sequentialNext == null) {
              return Column(
                children: [
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
                    child: Row(
                      children: [
                        Icon(Icons.verified_rounded, color: p.success, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Final Lesson Reached', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
                              Text('Complete this module to finish the course.', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Next Lesson', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                      const SizedBox(height: 8),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(sequentialNext['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                        subtitle: Text(
                          '${(sequentialNext['lesson_type'] ?? 'video').toString().toUpperCase()} • ${sequentialNext['duration_minutes'] ?? 10} min',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _loadLesson(sequentialNext['id'].toString()),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        if (_resources.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Course Resources', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                const SizedBox(height: 8),
                ..._resources.map((r) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.description_outlined, color: p.primary, size: 18),
                      title: Text(r['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 12.5)),
                      trailing: IconButton(
                        icon: Icon(Icons.download_rounded, size: 18, color: p.primary),
                        onPressed: () => _api.downloadResourceFile(LmsPalette.resolveUrl(r['file_url']?.toString()), r['file_name']?.toString() ?? 'resource.pdf'),
                      ),
                    )),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
