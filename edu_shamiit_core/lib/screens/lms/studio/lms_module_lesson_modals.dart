import 'dart:convert';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/screens/exams/screens/exam_paper_builder_screen.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_lesson_players.dart';
import '../widgets/lms_palette.dart';
import 'lms_content_library_view.dart';

/// Shows the Add / Edit Module modal matching Screenshot 3.
/// Returns `true` if a module was saved, or `null` if cancelled.
Future<bool?> showStudioModuleModal(
  BuildContext context, {
  required String courseId,
  required Map<String, dynamic> filters,
  required List<Map<String, dynamic>> existingModules,
  Map<String, dynamic>? existingModule,
  Future<void> Function(String createdChapterId)? onRequestAddLessonAfterCreate,
}) async {
  final p = LmsPalette.of(context);
  final api = LmsApiService.instance;

  final titleCtrl = TextEditingController(text: existingModule?['title']?.toString() ?? '');
  final codeCtrl = TextEditingController(text: existingModule?['module_code']?.toString() ?? 'MOD-${existingModules.length + 1}');
  final descCtrl = TextEditingController(text: existingModule?['description']?.toString() ?? '');
  final xpCtrl = TextEditingController(text: (existingModule?['xp_reward'] ?? 100).toString());

  int estMins = (existingModule?['estimated_duration_minutes'] as num?)?.toInt() ?? 35;
  int seqOrder = (existingModule?['chapter_order'] as num?)?.toInt() ?? (existingModules.length + 1);
  bool isActive = (existingModule?['status']?.toString() ?? 'active') == 'active';
  bool allowStudents = existingModule?['is_published'] != false;
  bool isPrereq = existingModule?['is_prerequisite'] == true;
  String? prereqChapterId = existingModule?['unlock_after_chapter_id']?.toString();
  String addMode = 'later'; // later | new_lesson | existing_lessons | import_lessons
  bool saving = false;

  void insertFormat(String token) {
    final text = descCtrl.text;
    descCtrl.text = text.isEmpty ? token : '$text\n$token';
  }

  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (c, setSt) {
        final isWide = MediaQuery.of(c).size.width >= 760;

        final leftForm = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Module Title *', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
            const SizedBox(height: 6),
            TextField(
              controller: titleCtrl,
              decoration: InputDecoration(
                hintText: 'e.g. Module 1: Core Concepts',
                filled: true,
                fillColor: p.surfaceAlt,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
              ),
            ),
            const SizedBox(height: 12),
            Text('Module Description', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _ToolbarMiniBtn('B', () => insertFormat('**Bold Text**'), p),
                          _ToolbarMiniBtn('I', () => insertFormat('_Italic Text_'), p, italic: true),
                          _ToolbarMiniBtn('U', () => insertFormat('__Underlined__'), p),
                          IconButton(icon: const Icon(Icons.format_list_bulleted_rounded, size: 17), onPressed: () => insertFormat('- Key point'), visualDensity: VisualDensity.compact),
                          IconButton(icon: const Icon(Icons.format_list_numbered_rounded, size: 17), onPressed: () => insertFormat('1. Step one'), visualDensity: VisualDensity.compact),
                          IconButton(icon: const Icon(Icons.link_rounded, size: 17), onPressed: () => insertFormat('[Reference](https://)'), visualDensity: VisualDensity.compact),
                        ],
                      ),
                    ),
                  ),
                  TextField(
                    controller: descCtrl,
                    maxLines: 3,
                    style: TextStyle(color: p.text, fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'Understand concepts, examples and learning outcomes...',
                      contentPadding: EdgeInsets.all(10),
                      border: InputBorder.none,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Estimated Duration', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
                      const SizedBox(height: 4),
                      _StepperBox(
                        p: p,
                        label: '$estMins mins',
                        onMinus: estMins > 5 ? () => setSt(() => estMins -= 5) : null,
                        onPlus: () => setSt(() => estMins += 5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Sequence Order', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
                      const SizedBox(height: 4),
                      _StepperBox(
                        p: p,
                        label: '$seqOrder',
                        onMinus: seqOrder > 1 ? () => setSt(() => seqOrder--) : null,
                        onPlus: () => setSt(() => seqOrder++),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: codeCtrl,
                    decoration: InputDecoration(labelText: 'Module Code', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: xpCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Module XP Reward', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ),
              ],
            ),
            if (existingModules.isNotEmpty) ...[
              const SizedBox(height: 10),
              AppSearchableDropdownFormField<String?>.fromMenuItems(
                key: ValueKey('mod_prereq_${prereqChapterId ?? 'none'}'),
                initialValue: existingModules.any((m) => m['id']?.toString() == prereqChapterId) ? prereqChapterId : null,
                isDense: true,
                allowClear: true,
                decoration: InputDecoration(labelText: 'Prerequisite Module (Optional)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                items: [
                  const DropdownMenuItem(value: null, child: Text('No Prerequisite')),
                  ...existingModules
                      .where((m) => m['id']?.toString() != existingModule?['id']?.toString())
                      .map((m) => DropdownMenuItem(value: m['id']?.toString(), child: Text(m['title']?.toString() ?? '', overflow: TextOverflow.ellipsis))),
                ],
                onChanged: (v) => setSt(() => prereqChapterId = v),
              ),
            ],
            const SizedBox(height: 10),
            Text('Module Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: isActive,
              onChanged: (v) => setSt(() => isActive = v ?? true),
              title: Text('Make this module active', style: TextStyle(color: p.text, fontSize: 12.5)),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: allowStudents,
              onChanged: (v) => setSt(() => allowStudents = v ?? true),
              title: Text('Allow students to view this module', style: TextStyle(color: p.text, fontSize: 12.5)),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: isPrereq,
              onChanged: (v) => setSt(() => isPrereq = v ?? false),
              title: Text('Set as prerequisite / sequential lock', style: TextStyle(color: p.text, fontSize: 12.5)),
            ),
          ],
        );

        final rightAddIn = Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.surfaceAlt,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Add in Module (Optional)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
              const SizedBox(height: 3),
              Text('You can add lessons now or add them later.', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
              const SizedBox(height: 12),
              ...[
                ('later', Icons.schedule_rounded, 'Add Lessons Later'),
                ('new_lesson', Icons.add_box_outlined, 'Create a New Lesson'),
                ('existing_lessons', Icons.layers_outlined, 'Add from Existing Lessons'),
                ('import_lessons', Icons.upload_file_outlined, 'Import Lessons'),
              ].map((opt) {
                final active = addMode == opt.$1;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => setSt(() => addMode = opt.$1),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      decoration: BoxDecoration(
                        color: active ? p.primary.withValues(alpha: 0.1) : p.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: active ? p.primary : p.border),
                      ),
                      child: Row(
                        children: [
                          Icon(opt.$2, size: 17, color: active ? p.primary : p.textMuted),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(opt.$3, style: TextStyle(color: p.text, fontWeight: active ? FontWeight.w700 : FontWeight.w600, fontSize: 12.5)),
                          ),
                          Icon(active ? Icons.radio_button_checked : Icons.radio_button_off, size: 17, color: active ? p.primary : p.textMuted),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        );

        Future<void> save({required bool addAnother, bool draft = false}) async {
          if (titleCtrl.text.trim().isEmpty) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Please enter a module title')));
            return;
          }
          setSt(() => saving = true);
          try {
            final res = await api.runCurriculumOp(
              existingModule == null ? 'create_chapter' : 'update_chapter',
              {
                'course_id': courseId,
                if (existingModule != null) 'chapter_id': existingModule['id'],
                'title': titleCtrl.text.trim(),
                'module_code': codeCtrl.text.trim(),
                'description': descCtrl.text.trim(),
                'estimated_duration_minutes': estMins,
                'chapter_order': seqOrder,
                'xp_reward': int.tryParse(xpCtrl.text) ?? 100,
                'is_published': draft ? false : allowStudents,
                'status': isActive ? 'active' : 'inactive',
                'is_prerequisite': isPrereq,
                'unlock_after_chapter_id': prereqChapterId,
              },
            );
            final newChapId = (res['chapter_id'] ?? existingModule?['id'] ?? '').toString();
            if (!ctx.mounted) return;
            if (addAnother) {
              titleCtrl.clear();
              descCtrl.clear();
              setSt(() {
                seqOrder++;
                codeCtrl.text = 'MOD-$seqOrder';
                saving = false;
              });
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Module saved! Add another below.')));
              return;
            }
            Navigator.pop(ctx, true);
            if (existingModule == null && addMode == 'new_lesson' && newChapId.isNotEmpty && onRequestAddLessonAfterCreate != null) {
              await onRequestAddLessonAfterCreate(newChapId);
            } else if (existingModule == null && addMode == 'existing_lessons' && newChapId.isNotEmpty && context.mounted) {
              await showImportExistingLessonsDialog(context, courseId: courseId, chapterId: newChapId);
            } else if (existingModule == null && addMode == 'import_lessons' && context.mounted) {
              await showImportCourseCurriculumDialog(context, targetCourseId: courseId);
            }
          } catch (e) {
            if (!ctx.mounted) return;
            setSt(() => saving = false);
            ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
          }
        }

        return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
          title: Row(
            children: [
              Icon(Icons.create_new_folder_outlined, color: p.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(existingModule == null ? 'Add Module' : 'Edit Module', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
              ),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx, false)),
            ],
          ),
          content: SizedBox(
            width: isWide ? 780 : 420,
            child: SingleChildScrollView(
              child: isWide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: leftForm),
                        const SizedBox(width: 16),
                        Expanded(flex: 4, child: rightAddIn),
                      ],
                    )
                  : Column(
                      children: [
                        leftForm,
                        const SizedBox(height: 14),
                        rightAddIn,
                      ],
                    ),
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            if (existingModule == null)
              OutlinedButton.icon(
                onPressed: saving ? null : () => save(addAnother: true),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Save & Add Another'),
              ),
            ElevatedButton.icon(
              onPressed: saving ? null : () => save(addAnother: false),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: saving ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_rounded, size: 17),
              label: Text(existingModule == null ? 'Add Module' : 'Update Module'),
            ),
          ],
        );
      },
    ),
  );
}

/// Shows the Complete 7-Type Lesson Creation & Editing Modal matching Screenshots 4, 5, 6, 7
/// AND integrates ERP Question Bank & Paper Builder for Quiz Lessons.
Future<bool?> showStudioLessonModal(
  BuildContext context, {
  required String courseId,
  required String chapterId,
  required String chapterTitle,
  required Map<String, dynamic> filters,
  required List<Map<String, dynamic>> siblingLessons,
  String? subjectId,
  Map<String, dynamic>? existingLesson,
}) async {
  final p = LmsPalette.of(context);
  final api = LmsApiService.instance;

  final lessonTypes = (filters['lesson_types'] as List? ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .where((t) => ['video', 'text', 'pdf', 'audio', 'presentation', 'interactive', 'quiz'].contains(t['code']?.toString().toLowerCase()))
      .toList();
  final criteriaList = (filters['completion_criteria'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  final titleCtrl = TextEditingController(text: existingLesson?['title']?.toString() ?? '');
  final codeCtrl = TextEditingController(text: existingLesson?['lesson_code']?.toString() ?? 'LES-${siblingLessons.length + 1}');
  final descCtrl = TextEditingController(text: existingLesson?['summary']?.toString() ?? '');
  final contentCtrl = TextEditingController(text: existingLesson?['content']?.toString() ?? '');
  final mediaCtrl = TextEditingController(text: existingLesson?['media_url']?.toString() ?? '');
  final thumbCtrl = TextEditingController(text: existingLesson?['thumbnail_url']?.toString() ?? '');
  final captionsCtrl = TextEditingController(text: existingLesson?['captions_url']?.toString() ?? '');
  final xpCtrl = TextEditingController(text: (existingLesson?['xp_reward'] ?? 50).toString());
  final pageRangeCtrl = TextEditingController(text: (existingLesson?['pdf_settings']?['page_range'] ?? '').toString());
  final outcomesCtrl = TextEditingController(text: ((existingLesson?['learning_outcomes'] as List?) ?? []).join('\n'));
  final takeawaysCtrl = TextEditingController(text: ((existingLesson?['key_takeaways'] as List?) ?? []).join('\n'));

  String activeType = (existingLesson?['lesson_type']?.toString() ?? 'video').toLowerCase();
  if (!['video', 'text', 'pdf', 'audio', 'presentation', 'interactive', 'quiz'].contains(activeType)) {
    activeType = 'video';
  }
  int estMins = (existingLesson?['duration_minutes'] as num?)?.toInt() ?? 12;
  int seqOrder = (existingLesson?['topic_order'] as num?)?.toInt() ?? (siblingLessons.length + 1);

  bool isActive = existingLesson?['is_active'] != false;
  bool trackCompletion = existingLesson?['track_completion'] != false;
  bool awardXp = existingLesson?['award_xp'] != false;
  bool allowComments = existingLesson?['allow_comments'] != false;
  bool allowNotes = existingLesson?['allow_notes'] != false;
  bool allowBookmarks = existingLesson?['allow_bookmarks'] != false;
  bool allowDownloads = existingLesson?['allow_downloads'] != false;
  bool isFreePreview = existingLesson?['is_free_preview'] == true;
  String? prereqTopicId = existingLesson?['unlock_after_topic_id']?.toString();

  // Type-specific settings
  String videoSourceMode = mediaCtrl.text.startsWith('http') ? 'link' : 'upload';
  String videoQuality = (existingLesson?['video_settings']?['quality'] ?? 'Auto (Recommended)').toString();
  String uploadedVideoName = mediaCtrl.text.isNotEmpty ? mediaCtrl.text.split('/').last : '';

  String pdfSourceMode = mediaCtrl.text.startsWith('http') ? 'link' : 'upload';
  String pdfDisplayMode = (existingLesson?['pdf_settings']?['display_mode'] ?? 'Embed Viewer (Recommended)').toString();
  String pdfDefaultZoom = (existingLesson?['pdf_settings']?['default_zoom'] ?? 'Fit to Page').toString();
  bool pdfAllowPrint = existingLesson?['pdf_settings']?['allow_print'] != false;
  bool pdfShowThumbnails = existingLesson?['pdf_settings']?['show_thumbnails'] != false;
  bool pdfFullscreenDefault = existingLesson?['pdf_settings']?['fullscreen_default'] == true;
  String uploadedPdfName = activeType == 'pdf' && mediaCtrl.text.isNotEmpty ? mediaCtrl.text.split('/').last : '';

  // Presentation slides state
  List<Map<String, dynamic>> slidesList = ((existingLesson?['slides_json'] as List?) ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  if (slidesList.isEmpty) {
    slidesList = [
      {'title': 'Slide 1: Overview', 'notes': 'Introduce key concept clearly.', 'bullets': ['Point 1', 'Point 2']},
    ];
  }

  // Interactive content & visual block builder state
  final iCfg = Map<String, dynamic>.from(existingLesson?['interactive_config'] as Map? ?? {});
  String interactiveSourceMode = (iCfg['source_mode'] ?? 'builder').toString(); // upload | embed | builder
  String interactiveTypeCode = (iCfg['interactive_type'] ?? 'HTML5_CUSTOM').toString();
  String interactiveLaunchMode = (iCfg['launch_mode'] ?? 'Embed in Lesson (Recommended)').toString();
  String interactiveCompletionRule = (iCfg['completion_rule'] ?? 'Complete the activity (100%)').toString();
  String interactiveViewport = (iCfg['viewport_size'] ?? 'Full Width (Responsive)').toString();
  bool interactiveAllowFullscreen = iCfg['allow_fullscreen'] != false;
  bool interactiveTrackXapi = iCfg['track_xapi'] != false;
  bool interactiveAllowReload = iCfg['allow_reload'] != false;
  bool interactiveShowInstructions = iCfg['show_instructions'] != false;
  List<Map<String, dynamic>> interactiveBlocks = ((iCfg['blocks'] as List?) ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  String previewDevice = 'desktop'; // desktop | tablet | mobile
  final List<String> undoStack = [];
  final List<String> redoStack = [];

  // Quiz & Question Bank / Paper Builder Integration State
  String? attachedExamId = existingLesson?['exam_id']?.toString();
  final qCfg = Map<String, dynamic>.from(existingLesson?['quiz_settings'] as Map? ?? {});
  String quizSourceMode = 'qb'; // qb | existing_exam | paper_builder
  List<Map<String, dynamic>> qbQuestions = [];
  List<Map<String, dynamic>> existingExams = [];
  bool loadingQuizCatalogs = false;
  final Set<String> selectedQbIds = {};
  final qbSearchCtrl = TextEditingController();
  final quizTitleCtrl = TextEditingController(text: titleCtrl.text.isNotEmpty ? titleCtrl.text : 'Lesson Quick Check');
  final quizDurationCtrl = TextEditingController(text: (qCfg['duration_minutes'] ?? 15).toString());
  final quizPassCtrl = TextEditingController(text: (qCfg['passing_pct'] ?? 40).toString());
  final quizAttemptsCtrl = TextEditingController(text: (qCfg['max_attempts'] ?? 3).toString());
  bool quizShuffleQ = qCfg['shuffle_questions'] == true;
  bool quizShuffleOpt = qCfg['shuffle_options'] == true;
  bool quizShowExp = qCfg['show_explanations'] != false;

  String defaultCriteriaFor(String t) {
    switch (t) {
      case 'video': return 'WATCH_90';
      case 'text': return 'READ_90';
      case 'pdf': return 'VIEW_PDF_90';
      case 'audio': return 'LISTEN_90';
      case 'presentation': return 'VIEW_ALL_SLIDES';
      case 'interactive': return 'COMPLETE_ACTIVITY_100';
      case 'quiz': return 'PASS_QUIZ';
      default: return 'READ_90';
    }
  }

  final rawCrit = existingLesson?['completion_criteria']?['code']?.toString().trim() ?? '';
  String completionCriteriaCode = (rawCrit.isEmpty || (activeType == 'text' && rawCrit == 'WATCH_90'))
      ? defaultCriteriaFor(activeType)
      : rawCrit;
  bool uploading = false;
  bool saving = false;
  bool textPreviewMode = false;
  final List<String> textUndoStack = [];
  final List<String> textRedoStack = [];

  void recordTextUndo() {
    if (textUndoStack.isEmpty || textUndoStack.last != contentCtrl.text) {
      textUndoStack.add(contentCtrl.text);
      if (textUndoStack.length > 40) textUndoStack.removeAt(0);
    }
    textRedoStack.clear();
  }

  Future<void> loadQuizSources(void Function(void Function()) setSt) async {
    setSt(() => loadingQuizCatalogs = true);
    try {
      final res = await Future.wait([
        api.runQuizBridgeOp('list_qb', payload: {'subject_id': subjectId, 'search': qbSearchCtrl.text}),
        api.runQuizBridgeOp('list_exams', payload: {'search': qbSearchCtrl.text}),
      ]);
      setSt(() {
        qbQuestions = ((res[0]['questions'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        existingExams = ((res[1]['exams'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        loadingQuizCatalogs = false;
      });
    } catch (_) {
      setSt(() => loadingQuizCatalogs = false);
    }
  }

  void pushUndo() {
    undoStack.add(json.encode(interactiveBlocks));
    redoStack.clear();
  }

  Future<void> uploadRealFile(void Function(void Function()) setSt, FileType ft, List<String>? exts, void Function(String url, String name, int bytesLen) onDone) async {
    final picked = await FilePicker.platform.pickFiles(type: ft, allowedExtensions: exts, withData: true);
    if (picked == null || picked.files.single.bytes == null) return;
    final f = picked.files.single;
    setSt(() => uploading = true);
    try {
      final url = await api.uploadLmsFile(f.bytes!, f.name);
      if (url != null) {
        onDone(url, f.name, f.bytes!.length);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload error: $e')));
      }
    } finally {
      setSt(() => uploading = false);
    }
  }

  void insertMarkdown(String snippet, {String? wrapLeft, String? wrapRight}) {
    recordTextUndo();
    final val = contentCtrl.text;
    final sel = contentCtrl.selection;
    if (sel.isValid && sel.start >= 0 && sel.end <= val.length) {
      if (wrapLeft != null && wrapRight != null && sel.end > sel.start) {
        final selectedText = val.substring(sel.start, sel.end);
        final replacement = '$wrapLeft$selectedText$wrapRight';
        contentCtrl.value = TextEditingValue(
          text: val.replaceRange(sel.start, sel.end, replacement),
          selection: TextSelection.collapsed(offset: sel.start + replacement.length),
        );
        return;
      }
      final nextText = val.replaceRange(sel.start, sel.end, snippet);
      contentCtrl.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: sel.start + snippet.length),
      );
    } else {
      final nextText = val.isEmpty ? snippet : '$val\n$snippet';
      contentCtrl.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: nextText.length),
      );
    }
  }

  Future<void> openTableBuilder(void Function(void Function()) setSt) async {
    int rows = 3;
    int cols = 3;
    final headerCtrls = List.generate(6, (i) => TextEditingController(text: 'Column ${i + 1}'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Insert Structured Table', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(460.0, MediaQuery.sizeOf(c).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _StepperBox(
                        p: p,
                        label: '$cols Cols',
                        onMinus: cols > 2 ? () => setD(() => cols--) : null,
                        onPlus: cols < 6 ? () => setD(() => cols++) : () {},
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StepperBox(
                        p: p,
                        label: '$rows Data Rows',
                        onMinus: rows > 1 ? () => setD(() => rows--) : null,
                        onPlus: rows < 10 ? () => setD(() => rows++) : () {},
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Column Headers', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(cols, (i) => SizedBox(
                    width: 140,
                    child: TextField(
                      controller: headerCtrls[i],
                      decoration: InputDecoration(isDense: true, labelText: 'Header ${i + 1}', border: OutlineInputBorder(borderRadius: BorderRadius.circular(8))),
                    ),
                  )),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(dCtx, true),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.table_chart_rounded, size: 17),
              label: const Text('Insert Table'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      final headers = List.generate(cols, (i) => headerCtrls[i].text.trim().isEmpty ? 'Col ${i + 1}' : headerCtrls[i].text.trim());
      final sep = List.filled(cols, '---');
      final buf = StringBuffer('\n| ${headers.join(' | ')} |\n| ${sep.join(' | ')} |\n');
      for (int r = 1; r <= rows; r++) {
        final cells = List.generate(cols, (c) => 'Value $r.${c + 1}');
        buf.writeln('| ${cells.join(' | ')} |');
      }
      insertMarkdown(buf.toString());
      setSt(() {});
    }
    for (final c in headerCtrls) {
      c.dispose();
    }
  }

  Future<void> openCodeBuilder(void Function(void Function()) setSt) async {
    String lang = 'python';
    final codeCtrl = TextEditingController(text: 'def solve(x):\n    return x * x\nprint(solve(5))');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Insert Code Block', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(520.0, MediaQuery.sizeOf(c).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('code_lang_$lang'),
                  initialValue: lang,
                  isDense: true,
                  decoration: InputDecoration(labelText: 'Programming Language', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: const ['python', 'dart', 'javascript', 'java', 'cpp', 'sql', 'html', 'css', 'bash']
                      .map((l) => DropdownMenuItem(value: l, child: Text(l.toUpperCase())))
                      .toList(),
                  onChanged: (v) => setD(() => lang = v ?? lang),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  maxLines: 8,
                  style: TextStyle(color: p.text, fontFamily: 'monospace', fontSize: 13),
                  decoration: InputDecoration(
                    labelText: 'Code Snippet',
                    filled: true,
                    fillColor: p.surfaceAlt,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(dCtx, true),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.code_rounded, size: 17),
              label: const Text('Insert Code'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && codeCtrl.text.trim().isNotEmpty) {
      insertMarkdown('\n```$lang\n${codeCtrl.text.trimRight()}\n```\n');
      setSt(() {});
    }
    codeCtrl.dispose();
  }

  Future<void> openEquationBuilder(void Function(void Function()) setSt) async {
    final eqCtrl = TextEditingController(text: r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}');
    const syms = ['√', 'π', '∑', '∫', '≠', '≤', '≥', '±', '÷', '×', 'α', 'β', 'θ', '²', '³', '→', '⇌'];
    const presets = {
      'Quadratic': r'x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
      'Discriminant': r'D = b^2 - 4ac',
      'Pythagoras': r'a^2 + b^2 = c^2',
      'Einstein': r'E = mc^2',
      'Photosynthesis': r'6CO_2 + 6H_2O \rightarrow C_6H_{12}O_6 + 6O_2',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Insert Mathematical / Scientific Formula', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(520.0, MediaQuery.sizeOf(c).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Quick Templates', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: presets.entries.map((e) => ActionChip(
                    label: Text(e.key, style: const TextStyle(fontSize: 11.5)),
                    onPressed: () => setD(() => eqCtrl.text = e.value),
                  )).toList(),
                ),
                const SizedBox(height: 8),
                Text('Math & Science Symbols', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: syms.map((s) => InkWell(
                    onTap: () => setD(() => eqCtrl.text = '${eqCtrl.text}$s'),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(6), border: Border.all(color: p.border)),
                      child: Text(s, style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                    ),
                  )).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: eqCtrl,
                  onChanged: (_) => setD(() {}),
                  decoration: InputDecoration(labelText: 'Formula Expression', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(dCtx, true),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.functions_rounded, size: 17),
              label: const Text('Insert Formula'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && eqCtrl.text.trim().isNotEmpty) {
      insertMarkdown('\n\$\$${eqCtrl.text.trim()}\$\$\n');
      setSt(() {});
    }
    eqCtrl.dispose();
  }

  Future<void> openImageDialog(void Function(void Function()) setSt) async {
    final urlCtrl = TextEditingController();
    final capCtrl = TextEditingController(text: 'Figure 1');
    bool imgUploading = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Insert Image / Diagram', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(480.0, MediaQuery.sizeOf(c).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OutlinedButton.icon(
                  onPressed: imgUploading
                      ? null
                      : () async {
                          final picked = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
                          if (picked == null || picked.files.single.bytes == null) return;
                          setD(() => imgUploading = true);
                          try {
                            final uploaded = await api.uploadLmsFile(picked.files.single.bytes!, picked.files.single.name);
                            if (uploaded != null) {
                              setD(() {
                                urlCtrl.text = uploaded;
                                if (capCtrl.text == 'Figure 1') capCtrl.text = picked.files.single.name;
                              });
                            }
                          } finally {
                            setD(() => imgUploading = false);
                          }
                        },
                  icon: imgUploading ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.cloud_upload_outlined),
                  label: Text(imgUploading ? 'Uploading Image...' : 'Upload Image from Computer (PNG/JPG)'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  onChanged: (_) => setD(() {}),
                  decoration: InputDecoration(labelText: 'Image URL or Uploaded Path *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: capCtrl,
                  decoration: InputDecoration(labelText: 'Figure Caption / Alt Text', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
                if (urlCtrl.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      height: 130,
                      width: double.infinity,
                      child: Image.network(
                        LmsPalette.resolveUrl(urlCtrl.text.trim()),
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Center(child: Text('Preview unavailable', style: TextStyle(color: p.textMuted, fontSize: 12))),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: urlCtrl.text.trim().isEmpty ? null : () => Navigator.pop(dCtx, true),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.add_photo_alternate_rounded, size: 17),
              label: const Text('Insert Image'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && urlCtrl.text.trim().isNotEmpty) {
      final cap = capCtrl.text.trim().isEmpty ? 'Diagram' : capCtrl.text.trim();
      insertMarkdown('\n![$cap](${urlCtrl.text.trim()})\n');
      setSt(() {});
    }
    urlCtrl.dispose();
    capCtrl.dispose();
  }

  Future<void> openCalloutOrLinkDialog(void Function(void Function()) setSt, {required bool isLink}) async {
    final c1 = TextEditingController(text: isLink ? 'Reference Guide' : 'Key Learning Objective');
    final c2 = TextEditingController(text: isLink ? 'https://' : 'Summarize the core principle or formula carefully here.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(isLink ? 'Insert Reference Link' : 'Insert Highlight Callout', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(440.0, MediaQuery.sizeOf(dCtx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: c1, decoration: InputDecoration(labelText: isLink ? 'Link Display Text' : 'Callout Heading', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
              const SizedBox(height: 10),
              TextField(controller: c2, maxLines: isLink ? 1 : 3, decoration: InputDecoration(labelText: isLink ? 'URL (https://...)' : 'Callout Body', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(dCtx, true),
            style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
            child: Text(isLink ? 'Insert Link' : 'Insert Callout'),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (isLink) {
        insertMarkdown('[${c1.text.trim()}](${c2.text.trim()})');
      } else {
        insertMarkdown('\n> **${c1.text.trim()}:** ${c2.text.trim()}\n');
      }
      setSt(() {});
    }
    c1.dispose();
    c2.dispose();
  }

  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (c, setSt) {
        final sz = MediaQuery.of(c).size;
        final isWide = sz.width >= 940;

        // Auto-fetch QB & Paper Builder exams first time Quiz tab is opened
        if (activeType == 'quiz' && qbQuestions.isEmpty && existingExams.isEmpty && !loadingQuizCatalogs) {
          Future.microtask(() => loadQuizSources(setSt));
        }

        Widget buildTypePills() {
          const items = [
            ('video', Icons.ondemand_video_rounded, 'Video'),
            ('text', Icons.article_outlined, 'Text'),
            ('pdf', Icons.picture_as_pdf_outlined, 'PDF'),
            ('audio', Icons.headphones_rounded, 'Audio'),
            ('presentation', Icons.slideshow_rounded, 'Presentation'),
            ('interactive', Icons.touch_app_outlined, 'Interactive'),
            ('quiz', Icons.quiz_outlined, 'Quiz'),
          ];
          Widget tileFor(({String id, IconData icon, String label}) it) {
            final active = activeType == it.id;
            return InkWell(
              onTap: () {
                setSt(() {
                  activeType = it.id;
                  completionCriteriaCode = defaultCriteriaFor(it.id);
                });
              },
              borderRadius: BorderRadius.circular(11),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                decoration: BoxDecoration(
                  color: active ? p.primary : p.surfaceAlt,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: active ? p.primary : p.border),
                  boxShadow: active
                      ? [BoxShadow(color: p.primary.withValues(alpha: 0.24), blurRadius: 8, offset: const Offset(0, 3))]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(it.icon, size: 19, color: active ? Colors.white : p.textMuted),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        it.label,
                        maxLines: 1,
                        style: TextStyle(
                          color: active ? Colors.white : p.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return LayoutBuilder(
            builder: (ctx, constraints) {
              if (constraints.maxWidth >= 430) {
                return Row(
                  children: [
                    for (int i = 0; i < items.length; i++) ...[
                      Expanded(child: tileFor((id: items[i].$1, icon: items[i].$2, label: items[i].$3))),
                      if (i < items.length - 1) const SizedBox(width: 6),
                    ],
                  ],
                );
              }
              final tileW = ((constraints.maxWidth - 18) / 4).clamp(66.0, 96.0);
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: items
                    .map((e) => SizedBox(width: tileW, child: tileFor((id: e.$1, icon: e.$2, label: e.$3))))
                    .toList(),
              );
            },
          );
        }

        Widget buildTypeSpecificEditor() {
          Widget modeTogglePill(String label, bool selected, VoidCallback onTap) => InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? p.primary.withValues(alpha: 0.10) : p.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: selected ? p.primary : p.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    size: 16,
                    color: selected ? p.primary : p.textMuted,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? p.text : p.textMuted,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

          if (activeType == 'video') {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    modeTogglePill('Upload Video', videoSourceMode == 'upload', () => setSt(() => videoSourceMode = 'upload')),
                    modeTogglePill('Add Video Link (YouTube / Vimeo / etc.)', videoSourceMode == 'link', () => setSt(() => videoSourceMode = 'link')),
                  ],
                ),
                const SizedBox(height: 10),
                if (videoSourceMode == 'upload')
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.primary.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.10), shape: BoxShape.circle),
                          child: Icon(Icons.cloud_upload_outlined, size: 28, color: p.primary),
                        ),
                        const SizedBox(height: 8),
                        Text('Drag and drop video here or click to upload', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13), textAlign: TextAlign.center),
                        const SizedBox(height: 2),
                        Text('Supported formats: MP4, WebM, MOV, AVI • Max size: 50 MB', style: TextStyle(color: p.textMuted, fontSize: 11), textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: uploading
                                  ? null
                                  : () => uploadRealFile(setSt, FileType.custom, ['mp4', 'webm', 'mov', 'avi'], (url, name, _) {
                                        setSt(() {
                                          mediaCtrl.text = url;
                                          uploadedVideoName = name;
                                        });
                                      }),
                              icon: uploading ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(Icons.upload_rounded, size: 17, color: p.primary),
                              label: Text(uploading ? 'Uploading...' : 'Choose Video', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700)),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: p.primary.withValues(alpha: 0.4)),
                                backgroundColor: p.surface,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await StudioContentLibraryV2View.pickLibraryResource(context, filters, initialResourceType: 'video');
                                if (picked != null) {
                                  await api.runContentLibraryV2Op('link_to_lessons', payload: {
                                    'resource_id': picked['id'],
                                    'course_id': courseId,
                                    'chapter_id': chapterId,
                                    if (existingLesson?['id'] != null) 'topic_id': existingLesson!['id'],
                                  });
                                  setSt(() {
                                    mediaCtrl.text = picked['file_url']?.toString() ?? '';
                                    uploadedVideoName = picked['title']?.toString() ?? 'Library Video';
                                  });
                                }
                              },
                              icon: const Icon(Icons.folder_copy_outlined, size: 17),
                              label: const Text('Pick from Content Library'),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: p.border),
                                backgroundColor: p.surface,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  TextField(
                    controller: mediaCtrl,
                    decoration: InputDecoration(labelText: 'Video Stream / YouTube / Vimeo URL', filled: true, fillColor: p.surfaceAlt, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                if (mediaCtrl.text.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                    child: LayoutBuilder(
                      builder: (_, vc) {
                        final thumbTile = Container(
                          width: vc.maxWidth >= 340 ? 92 : 70,
                          height: vc.maxWidth >= 340 ? 52 : 42,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            color: p.primary.withValues(alpha: 0.14),
                            border: Border.all(color: p.border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              if (thumbCtrl.text.trim().isNotEmpty)
                                Positioned.fill(
                                  child: Image.network(
                                    LmsPalette.resolveUrl(thumbCtrl.text),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                  ),
                                ),
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
                                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
                              ),
                              Positioned(
                                right: 4,
                                bottom: 3,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(4)),
                                  child: Text('${estMins.toString().padLeft(2, '0')}:00', style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ],
                          ),
                        );
                        final infoCol = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(uploadedVideoName.isNotEmpty ? uploadedVideoName : mediaCtrl.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                            const SizedBox(height: 2),
                            Text('Server progress verification active', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.textMuted, fontSize: 11)),
                          ],
                        );
                        final uploadedBadge = Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: p.success.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_rounded, size: 13, color: p.success),
                              const SizedBox(width: 4),
                              Text('Uploaded', style: TextStyle(color: p.success, fontWeight: FontWeight.w700, fontSize: 11)),
                            ],
                          ),
                        );
                        final deleteBtn = InkWell(
                          onTap: () => setSt(() {
                            mediaCtrl.clear();
                            uploadedVideoName = '';
                          }),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: p.danger.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: p.danger.withValues(alpha: 0.22)),
                            ),
                            child: Icon(Icons.delete_outline_rounded, color: p.danger, size: 16),
                          ),
                        );

                        if (vc.maxWidth >= 340) {
                          return Row(
                            children: [
                              thumbTile,
                              const SizedBox(width: 10),
                              Expanded(child: infoCol),
                              const SizedBox(width: 6),
                              uploadedBadge,
                              const SizedBox(width: 6),
                              deleteBtn,
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                thumbTile,
                                const SizedBox(width: 10),
                                Expanded(child: infoCol),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [uploadedBadge, deleteBtn],
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text('Video Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.surfaceAlt.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: LayoutBuilder(
                    builder: (_, vsC) {
                      final captionsCol = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Captions / Subtitles', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w700, fontSize: 11.5)),
                          const SizedBox(height: 5),
                          SizedBox(
                            height: 38,
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () => uploadRealFile(setSt, FileType.custom, ['srt', 'vtt', 'txt'], (url, name, _) {
                                setSt(() => captionsCtrl.text = url);
                              }),
                              icon: Icon(Icons.closed_caption_outlined, size: 16, color: p.primary),
                              label: Text(
                                captionsCtrl.text.isEmpty ? 'Upload Subtitle (SRT/VTT)' : 'Subtitle Attached',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: p.border),
                                backgroundColor: p.surface,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                        ],
                      );
                      final qualityField = AppSearchableDropdownFormField<String>.fromMenuItems(
                        key: ValueKey('vid_q_$videoQuality'),
                        initialValue: videoQuality,
                        isDense: true,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: 'Video Quality (Optional)', filled: true, fillColor: p.surface, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        items: const [
                          DropdownMenuItem(value: 'Auto (Recommended)', child: Text('Auto (Recommended)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: '1080p HD', child: Text('1080p HD', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: '720p Standard', child: Text('720p Standard', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setSt(() => videoQuality = v ?? videoQuality),
                      );

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (vsC.maxWidth >= 340)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(child: captionsCol),
                                const SizedBox(width: 10),
                                Expanded(child: qualityField),
                              ],
                            )
                          else ...[
                            captionsCol,
                            const SizedBox(height: 10),
                            qualityField,
                          ],
                          const SizedBox(height: 12),
                          Text('Thumbnail (Optional)', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
                          const SizedBox(height: 6),
                      Row(
                        children: [
                          Container(
                            width: 84,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: p.surface,
                              border: Border.all(color: p.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: thumbCtrl.text.trim().isEmpty
                                ? Icon(Icons.image_outlined, size: 22, color: p.textMuted)
                                : Image.network(
                                    LmsPalette.resolveUrl(thumbCtrl.text),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Icon(Icons.image_outlined, size: 22, color: p.textMuted),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  height: 34,
                                  child: OutlinedButton.icon(
                                    onPressed: () => uploadRealFile(setSt, FileType.image, null, (url, name, _) {
                                      setSt(() => thumbCtrl.text = url);
                                    }),
                                    icon: Icon(Icons.upload_rounded, size: 15, color: p.primary),
                                    label: Text(
                                      thumbCtrl.text.isEmpty ? 'Upload Thumbnail' : 'Change Thumbnail',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(color: p.border),
                                      backgroundColor: p.surface,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text('JPG, PNG (Max 5 MB)', style: TextStyle(color: p.textMuted, fontSize: 10.5)),
                              ],
                            ),
                          ),
                          if (thumbCtrl.text.isNotEmpty)
                            IconButton(
                              onPressed: () => setSt(() => thumbCtrl.clear()),
                              icon: Icon(Icons.delete_outline_rounded, size: 17, color: p.danger),
                            ),
                        ],
                      ),
                    ],
                  );
                    },
                  ),
                ),
              ],
            );
          }

          if (activeType == 'text') {
            final wordCount = contentCtrl.text.trim().isEmpty ? 0 : contentCtrl.text.trim().split(RegExp(r'\s+')).length;
            final readMins = (wordCount / 180).ceil().clamp(1, 90);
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
                      Text('Text Content Editor', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('$wordCount words • ~$readMins min read', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                          ChoiceChip(label: const Text('Edit'), selected: !textPreviewMode, onSelected: (_) => setSt(() => textPreviewMode = false)),
                          ChoiceChip(label: const Text('Student Preview'), selected: textPreviewMode, onSelected: (_) => setSt(() => textPreviewMode = true)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (textPreviewMode)
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 280, maxHeight: 380),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.primary.withValues(alpha: 0.25)),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                            child: Text('LIVE STUDENT READING VIEW', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 10.5, letterSpacing: 0.6)),
                          ),
                          const SizedBox(height: 10),
                          Text(titleCtrl.text.isEmpty ? 'Lesson Preview' : titleCtrl.text, style: TextStyle(color: p.text, fontWeight: FontWeight.w900, fontSize: 19)),
                          if (descCtrl.text.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(descCtrl.text.trim(), style: TextStyle(color: p.textMuted, fontSize: 13)),
                          ],
                          const Divider(height: 20),
                          LmsRichContentBody(
                            markdown: contentCtrl.text.isEmpty ? 'Start writing your rich lesson in Edit mode...' : contentCtrl.text,
                            palette: p,
                            fontSize: 14,
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                    child: Column(
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                          decoration: BoxDecoration(
                            color: p.surface.withValues(alpha: 0.7),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                            border: Border(bottom: BorderSide(color: p.border)),
                          ),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              _ToolbarMiniBtn('H1', () { insertMarkdown('\n# Section Heading\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('H2', () { insertMarkdown('\n## Subheading\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('H3', () { insertMarkdown('\n### Topic Point\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('B', () { insertMarkdown('**Bold Concept**', wrapLeft: '**', wrapRight: '**'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('I', () { insertMarkdown('_Emphasis_', wrapLeft: '_', wrapRight: '_'); setSt(() {}); }, p, italic: true),
                              _ToolbarMiniBtn('`<>`', () { insertMarkdown('`inline_code`', wrapLeft: '`', wrapRight: '`'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('List', () { insertMarkdown('\n- Key concept point\n- Supporting detail\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('1.2.', () { insertMarkdown('\n1. First step\n2. Second step\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('Callout', () => openCalloutOrLinkDialog(setSt, isLink: false), p),
                              _ToolbarMiniBtn('Table', () => openTableBuilder(setSt), p),
                              _ToolbarMiniBtn('fx', () => openEquationBuilder(setSt), p),
                              _ToolbarMiniBtn('Code', () => openCodeBuilder(setSt), p),
                              _ToolbarMiniBtn('Img', () => openImageDialog(setSt), p),
                              _ToolbarMiniBtn('Link', () => openCalloutOrLinkDialog(setSt, isLink: true), p),
                              _ToolbarMiniBtn('Line', () { insertMarkdown('\n---\n'); setSt(() {}); }, p),
                              _ToolbarMiniBtn('Undo', () {
                                if (textUndoStack.isNotEmpty) {
                                  textRedoStack.add(contentCtrl.text);
                                  contentCtrl.text = textUndoStack.removeLast();
                                  setSt(() {});
                                }
                              }, p),
                              _ToolbarMiniBtn('Redo', () {
                                if (textRedoStack.isNotEmpty) {
                                  textUndoStack.add(contentCtrl.text);
                                  contentCtrl.text = textRedoStack.removeLast();
                                  setSt(() {});
                                }
                              }, p),
                            ],
                          ),
                        ),
                        TextField(
                          controller: contentCtrl,
                          maxLines: 12,
                          onChanged: (_) => setSt(() {}),
                          style: TextStyle(color: p.text, fontSize: 13.5, height: 1.55),
                          decoration: const InputDecoration(
                            hintText: 'Author rich textbook lessons: headings, bold terms, interactive tables, code blocks, math formulas, callouts & diagrams...',
                            contentPadding: EdgeInsets.all(14),
                            border: InputBorder.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: takeawaysCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: 'Key Takeaways (one per line)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ],
            );
          }

          if (activeType == 'pdf') {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(label: const Text('Upload PDF'), selected: pdfSourceMode == 'upload', onSelected: (_) => setSt(() => pdfSourceMode = 'upload')),
                    ChoiceChip(label: const Text('Add PDF Link (Existing URL)'), selected: pdfSourceMode == 'link', onSelected: (_) => setSt(() => pdfSourceMode = 'link')),
                  ],
                ),
                const SizedBox(height: 10),
                if (pdfSourceMode == 'upload')
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.primary.withValues(alpha: 0.35))),
                    child: Column(
                      children: [
                        Icon(Icons.picture_as_pdf_rounded, size: 32, color: p.danger),
                        const SizedBox(height: 6),
                        Text('Drag and drop PDF here or click to upload', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                        Text('Supported format: PDF • Max size: 50 MB', style: TextStyle(color: p.textMuted, fontSize: 11)),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: uploading
                                  ? null
                                  : () => uploadRealFile(setSt, FileType.custom, ['pdf'], (url, name, _) {
                                        setSt(() {
                                          mediaCtrl.text = url;
                                          uploadedPdfName = name;
                                        });
                                      }),
                              icon: const Icon(Icons.upload_file_rounded, size: 17),
                              label: Text(uploading ? 'Uploading...' : 'Choose PDF'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await StudioContentLibraryV2View.pickLibraryResource(context, filters, initialResourceType: 'document');
                                if (picked != null) {
                                  await api.runContentLibraryV2Op('link_to_lessons', payload: {
                                    'resource_id': picked['id'],
                                    'course_id': courseId,
                                    'chapter_id': chapterId,
                                    if (existingLesson?['id'] != null) 'topic_id': existingLesson!['id'],
                                  });
                                  setSt(() {
                                    mediaCtrl.text = picked['file_url']?.toString() ?? '';
                                    uploadedPdfName = picked['title']?.toString() ?? 'Library PDF';
                                  });
                                }
                              },
                              icon: const Icon(Icons.folder_copy_outlined, size: 17),
                              label: const Text('Pick from Content Library'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  TextField(
                    controller: mediaCtrl,
                    decoration: InputDecoration(labelText: 'PDF Document URL', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                if (mediaCtrl.text.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                    child: Row(
                      children: [
                        Icon(Icons.picture_as_pdf_rounded, color: p.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(uploadedPdfName.isNotEmpty ? uploadedPdfName : mediaCtrl.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.visibility_outlined, size: 18),
                          tooltip: 'Download/Preview PDF',
                          onPressed: () => api.downloadResourceFile(LmsPalette.resolveUrl(mediaCtrl.text), uploadedPdfName.isEmpty ? 'notes.pdf' : uploadedPdfName),
                        ),
                        IconButton(icon: Icon(Icons.delete_outline_rounded, color: p.danger, size: 18), onPressed: () => setSt(() { mediaCtrl.clear(); uploadedPdfName = ''; })),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text('PDF Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        key: ValueKey('pdf_disp_$pdfDisplayMode'),
                        initialValue: pdfDisplayMode,
                        isDense: true,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: 'Display Mode', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        items: const [
                          DropdownMenuItem(value: 'Embed Viewer (Recommended)', child: Text('Embed Viewer (Recommended)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Download Card', child: Text('Download Card', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setSt(() => pdfDisplayMode = v ?? pdfDisplayMode),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        key: ValueKey('pdf_zoom_$pdfDefaultZoom'),
                        initialValue: pdfDefaultZoom,
                        isDense: true,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: 'Default Zoom', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        items: const [
                          DropdownMenuItem(value: 'Fit to Page', child: Text('Fit to Page', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Fit to Width', child: Text('Fit to Width', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: '125%', child: Text('125%', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setSt(() => pdfDefaultZoom = v ?? pdfDefaultZoom),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  children: [
                    FilterChip(label: const Text('Allow Print'), selected: pdfAllowPrint, onSelected: (v) => setSt(() => pdfAllowPrint = v)),
                    FilterChip(label: const Text('Show Page Thumbnails'), selected: pdfShowThumbnails, onSelected: (v) => setSt(() => pdfShowThumbnails = v)),
                    FilterChip(label: const Text('Full Screen by Default'), selected: pdfFullscreenDefault, onSelected: (v) => setSt(() => pdfFullscreenDefault = v)),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: pageRangeCtrl,
                  decoration: InputDecoration(labelText: 'Page Range (Optional, e.g. 1-10, 15)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ],
            );
          }

          if (activeType == 'audio') {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OutlinedButton.icon(
                  onPressed: uploading
                      ? null
                      : () => uploadRealFile(setSt, FileType.custom, ['mp3', 'wav', 'm4a', 'ogg'], (url, name, _) {
                            setSt(() => mediaCtrl.text = url);
                          }),
                  icon: const Icon(Icons.audiotrack_rounded, size: 17),
                  label: Text(uploading ? 'Uploading Audio...' : 'Upload Audio File (MP3 / WAV)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: mediaCtrl,
                  decoration: InputDecoration(labelText: 'Audio URL (or /api/lms/assets/audio/...)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: contentCtrl,
                  maxLines: 6,
                  decoration: InputDecoration(labelText: 'Audio Transcript & Listening Notes', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ],
            );
          }

          if (activeType == 'presentation') {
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
                      Text('Slide Deck Builder (${slidesList.length} Slides)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => uploadRealFile(setSt, FileType.custom, ['ppt', 'pptx', 'pdf'], (url, name, _) {
                              setSt(() => mediaCtrl.text = url);
                            }),
                            icon: const Icon(Icons.upload_file_rounded, size: 16),
                            label: const Text('Upload PPT/PDF'),
                          ),
                          ElevatedButton.icon(
                            onPressed: () => setSt(() => slidesList.add({'title': 'Slide ${slidesList.length + 1}: New Topic', 'notes': 'Speaker notes', 'bullets': ['Point A']})),
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Add Slide'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ...slidesList.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final sl = entry.value;
                  return Card(
                    color: p.surfaceAlt,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              CircleAvatar(radius: 13, backgroundColor: p.primary, child: Text('${idx + 1}', style: const TextStyle(color: Colors.white, fontSize: 11))),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  initialValue: sl['title']?.toString() ?? '',
                                  decoration: const InputDecoration(labelText: 'Slide Heading', isDense: true),
                                  onChanged: (v) => sl['title'] = v,
                                ),
                              ),
                              IconButton(
                                icon: Icon(Icons.delete_outline, color: p.danger, size: 18),
                                onPressed: slidesList.length > 1 ? () => setSt(() => slidesList.removeAt(idx)) : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            initialValue: sl['notes']?.toString() ?? '',
                            maxLines: 2,
                            decoration: const InputDecoration(labelText: 'Slide Content / Speaker Notes', isDense: true),
                            onChanged: (v) => sl['notes'] = v,
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            );
          }

          if (activeType == 'interactive') {
            final iTypeList = (filters['interactive_types'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(label: const Text('Upload Interactive File'), selected: interactiveSourceMode == 'upload', onSelected: (_) => setSt(() => interactiveSourceMode = 'upload')),
                    ChoiceChip(label: const Text('Add External Link (Embed)'), selected: interactiveSourceMode == 'embed', onSelected: (_) => setSt(() => interactiveSourceMode = 'embed')),
                    ChoiceChip(label: const Text('Build Interactive (Online)'), selected: interactiveSourceMode == 'builder', onSelected: (_) => setSt(() => interactiveSourceMode = 'builder')),
                  ],
                ),
                const SizedBox(height: 10),
                if (interactiveSourceMode == 'upload') ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.primary.withValues(alpha: 0.35))),
                    child: Column(
                      children: [
                        Icon(Icons.archive_outlined, size: 28, color: p.primary),
                        const SizedBox(height: 4),
                        Text('Drag and drop an interactive package (ZIP, H5P, SCORM 1.2/2004, xAPI)', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5), textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () => uploadRealFile(setSt, FileType.custom, ['zip', 'h5p', 'html'], (url, name, _) {
                            setSt(() => mediaCtrl.text = url);
                          }),
                          icon: const Icon(Icons.upload_file_rounded, size: 17),
                          label: const Text('Choose Package File'),
                        ),
                      ],
                    ),
                  ),
                ] else if (interactiveSourceMode == 'embed') ...[
                  TextField(
                    controller: mediaCtrl,
                    decoration: InputDecoration(labelText: 'Sandboxed Interactive Embed URL (GeoGebra / PhET / H5P)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ] else ...[
                  // Visual 3-Part Online Interactive Block Builder
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                    child: Column(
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
                              Text('Interactive Activity Blocks (${interactiveBlocks.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 12.5)),
                              Wrap(
                                spacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.undo_rounded, size: 17),
                                    tooltip: 'Undo',
                                    onPressed: undoStack.isEmpty
                                        ? null
                                        : () => setSt(() {
                                              redoStack.add(json.encode(interactiveBlocks));
                                              final prev = json.decode(undoStack.removeLast()) as List;
                                              interactiveBlocks = prev.map((e) => Map<String, dynamic>.from(e as Map)).toList();
                                            }),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.redo_rounded, size: 17),
                                    tooltip: 'Redo',
                                    onPressed: redoStack.isEmpty
                                        ? null
                                        : () => setSt(() {
                                              undoStack.add(json.encode(interactiveBlocks));
                                              final nxt = json.decode(redoStack.removeLast()) as List;
                                              interactiveBlocks = nxt.map((e) => Map<String, dynamic>.from(e as Map)).toList();
                                            }),
                                  ),
                                  ChoiceChip(label: const Text('Desktop'), selected: previewDevice == 'desktop', onSelected: (_) => setSt(() => previewDevice = 'desktop')),
                                  ChoiceChip(label: const Text('Mobile'), selected: previewDevice == 'mobile', onSelected: (_) => setSt(() => previewDevice = 'mobile')),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text('Component Palette (Click to add block):', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ('flashcards', 'Flashcards'),
                            ('matching', 'Matching Pairs'),
                            ('drag_drop', 'Drag & Drop'),
                            ('hotspot', 'Hotspots'),
                            ('accordion', 'Accordion'),
                            ('true_false', 'True / False Check'),
                            ('fill_blanks', 'Fill in Blanks'),
                          ].map((b) => ActionChip(
                                avatar: Icon(Icons.add_circle_outline, size: 15, color: p.primary),
                                label: Text(b.$2, style: const TextStyle(fontSize: 11.5)),
                                onPressed: () {
                                  setSt(() {
                                    pushUndo();
                                    interactiveBlocks.add({
                                      'type': b.$1,
                                      'title': '${b.$2} Activity',
                                      'prompt': 'Complete this ${b.$2.toLowerCase()} check.',
                                      'front': 'Key Concept',
                                      'back': 'Detailed Explanation',
                                      'items': ['Pair 1 -> Match A', 'Pair 2 -> Match B'],
                                      'correct_answer': 'True',
                                      'xp': 25,
                                    });
                                  });
                                },
                              )).toList(),
                        ),
                        const SizedBox(height: 8),
                        if (interactiveBlocks.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('No blocks added yet — tap a component above to build!', style: TextStyle(color: p.textMuted, fontSize: 12))),
                          )
                        else
                          Center(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: previewDevice == 'mobile' ? 320 : double.infinity),
                              child: Column(
                                children: interactiveBlocks.asMap().entries.map((entry) {
                                  final idx = entry.key;
                                  final blk = entry.value;
                                  return Card(
                                    color: p.surface,
                                    margin: const EdgeInsets.only(bottom: 8),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Column(
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                                                child: Text(blk['type'].toString().toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 10.5)),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: TextFormField(
                                                  initialValue: blk['title']?.toString() ?? '',
                                                  decoration: const InputDecoration(isDense: true, hintText: 'Block title'),
                                                  onChanged: (v) => blk['title'] = v,
                                                ),
                                              ),
                                              IconButton(
                                                icon: Icon(Icons.delete_outline, color: p.danger, size: 18),
                                                onPressed: () => setSt(() {
                                                  pushUndo();
                                                  interactiveBlocks.removeAt(idx);
                                                }),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          TextFormField(
                                            initialValue: blk['prompt']?.toString() ?? '',
                                            decoration: const InputDecoration(labelText: 'Prompt / Instructions / Pairs (comma-separated)', isDense: true),
                                            onChanged: (v) => blk['prompt'] = v,
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text('Interactive Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        key: ValueKey('int_type_$interactiveTypeCode'),
                        initialValue: iTypeList.any((i) => i['code']?.toString() == interactiveTypeCode) ? interactiveTypeCode : null,
                        isDense: true,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: 'Content Type', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        items: iTypeList.map((i) => DropdownMenuItem(value: i['code']?.toString(), child: Text(i['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                        onChanged: (v) => setSt(() => interactiveTypeCode = v ?? interactiveTypeCode),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        key: ValueKey('int_launch_$interactiveLaunchMode'),
                        initialValue: interactiveLaunchMode,
                        isDense: true,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: 'Launch Mode', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        items: const [
                          DropdownMenuItem(value: 'Embed in Lesson (Recommended)', child: Text('Embed in Lesson (Recommended)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'Sandboxed New Tab', child: Text('Sandboxed New Tab', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setSt(() => interactiveLaunchMode = v ?? interactiveLaunchMode),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(label: const Text('Allow Fullscreen'), selected: interactiveAllowFullscreen, onSelected: (v) => setSt(() => interactiveAllowFullscreen = v)),
                    FilterChip(label: const Text('Track Detailed Progress (xAPI)'), selected: interactiveTrackXapi, onSelected: (v) => setSt(() => interactiveTrackXapi = v)),
                    FilterChip(label: const Text('Allow Reload / Restart'), selected: interactiveAllowReload, onSelected: (v) => setSt(() => interactiveAllowReload = v)),
                    FilterChip(label: const Text('Show Activity Instructions'), selected: interactiveShowInstructions, onSelected: (v) => setSt(() => interactiveShowInstructions = v)),
                  ],
                ),
              ],
            );
          }

          // activeType == 'quiz': Integrated with ERP Question Bank & Paper Builder!
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: p.primary.withValues(alpha: 0.25))),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: p.primary, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        attachedExamId != null && attachedExamId!.isNotEmpty
                            ? 'Linked ERP Exam/Paper ID: $attachedExamId (Auto-evaluated via Exam Engine)'
                            : 'Select questions from Question Bank or build a multi-section Paper via Paper Builder.',
                        style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(label: const Text('Pick from Question Bank'), selected: quizSourceMode == 'qb', onSelected: (_) => setSt(() => quizSourceMode = 'qb')),
                  ChoiceChip(label: const Text('Select Existing Exam / Paper'), selected: quizSourceMode == 'existing_exam', onSelected: (_) => setSt(() => quizSourceMode = 'existing_exam')),
                  ActionChip(
                    avatar: Icon(Icons.design_services_outlined, size: 16, color: p.primary),
                    label: const Text('Open Paper Builder'),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => ExamPaperBuilderScreen(examId: attachedExamId)),
                      );
                      loadQuizSources(setSt);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qbSearchCtrl,
                onSubmitted: (_) => loadQuizSources(setSt),
                decoration: InputDecoration(
                  hintText: quizSourceMode == 'qb' ? 'Search Question Bank questions by text or chapter...' : 'Search existing exams & papers...',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: IconButton(icon: const Icon(Icons.refresh_rounded, size: 18), onPressed: () => loadQuizSources(setSt)),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 8),
              if (loadingQuizCatalogs)
                const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
              else if (quizSourceMode == 'qb') ...[
                Text('Selected from Question Bank: ${selectedQbIds.length} questions', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12)),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 210),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                  child: qbQuestions.isEmpty
                      ? const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('No Question Bank items matched.')))
                      : ListView.separated(
                          itemCount: qbQuestions.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (c, i) {
                            final q = qbQuestions[i];
                            final qid = q['id'].toString();
                            final checked = selectedQbIds.contains(qid);
                            return CheckboxListTile(
                              dense: true,
                              value: checked,
                              onChanged: (v) => setSt(() {
                                if (v == true) {
                                  selectedQbIds.add(qid);
                                } else {
                                  selectedQbIds.remove(qid);
                                }
                              }),
                              title: Text(q['question_text']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                              subtitle: Text('${q['subject_name']} • ${q['difficulty']} • ${q['question_type']} • ${q['marks']} marks', style: TextStyle(color: p.textMuted, fontSize: 11)),
                            );
                          },
                        ),
                ),
              ] else ...[
                Container(
                  constraints: const BoxConstraints(maxHeight: 210),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                  child: existingExams.isEmpty
                      ? const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('No exams/papers found.')))
                      : ListView.separated(
                          itemCount: existingExams.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (c, i) {
                            final ex = existingExams[i];
                            final eid = ex['id'].toString();
                            final sel = attachedExamId == eid;
                            return ListTile(
                              dense: true,
                              selected: sel,
                              selectedTileColor: p.primary.withValues(alpha: 0.1),
                              leading: Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off, color: sel ? p.primary : p.textMuted),
                              title: Text(ex['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                              subtitle: Text('${ex['subject_name']} • ${ex['question_count']} Qs • ${ex['total_marks']} marks • ${ex['paper_type']}', style: TextStyle(color: p.textMuted, fontSize: 11)),
                              onTap: () => setSt(() {
                                attachedExamId = eid;
                                if (titleCtrl.text.trim().isEmpty) titleCtrl.text = ex['title'].toString();
                              }),
                            );
                          },
                        ),
                ),
              ],
              const SizedBox(height: 10),
              Text('LMS Quiz Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: TextField(controller: quizDurationCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Time Limit (Mins)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: quizPassCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Passing %', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: quizAttemptsCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Attempts', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(label: const Text('Shuffle Questions'), selected: quizShuffleQ, onSelected: (v) => setSt(() => quizShuffleQ = v)),
                  FilterChip(label: const Text('Shuffle Options'), selected: quizShuffleOpt, onSelected: (v) => setSt(() => quizShuffleOpt = v)),
                  FilterChip(label: const Text('Show Explanations'), selected: quizShowExp, onSelected: (v) => setSt(() => quizShowExp = v)),
                ],
              ),
            ],
          );
        }

        Widget compactCheckRow(String label, String tip, bool val, ValueChanged<bool> onChanged) {
          return InkWell(
            onTap: () => onChanged(!val),
            borderRadius: BorderRadius.circular(7),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.5, horizontal: 2),
              child: Row(
                children: [
                  Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: val ? p.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: val ? p.primary : p.textMuted.withValues(alpha: 0.6), width: 1.5),
                    ),
                    child: val ? const Icon(Icons.check_rounded, size: 13, color: Colors.white) : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: tip,
                    child: Icon(Icons.info_outline_rounded, size: 13.5, color: p.textMuted.withValues(alpha: 0.75)),
                  ),
                ],
              ),
            ),
          );
        }

        void applyDescFmt(String before, String after, String placeholder) {
          final val = descCtrl.value;
          final sel = val.selection;
          final text = val.text;
          final start = sel.isValid ? sel.start : text.length;
          final end = sel.isValid ? sel.end : text.length;
          final selected = start < end ? text.substring(start, end) : placeholder;
          final inserted = '$before$selected$after';
          descCtrl.value = TextEditingValue(
            text: text.replaceRange(start, end, inserted),
            selection: TextSelection.collapsed(offset: start + inserted.length),
          );
        }

        Widget descMiniBtn(Widget child, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Container(width: 26, height: 24, alignment: Alignment.center, child: child),
          ),
        );

        final learningCol = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Learning Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 6),
            compactCheckRow('Make this lesson active', 'Visible to enrolled learners when course is published', isActive, (v) => setSt(() => isActive = v)),
            compactCheckRow('Track completion', 'Record learner progress percentage and completed status', trackCompletion, (v) => setSt(() => trackCompletion = v)),
            compactCheckRow('Award XP on completion', 'Grant XP points automatically once completion criteria is met', awardXp, (v) => setSt(() => awardXp = v)),
          ],
        );

        final criteriaAndXpCol = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppSearchableDropdownFormField<String>.fromMenuItems(
              key: ValueKey('crit_${activeType}_$completionCriteriaCode'),
              initialValue: criteriaList.any((cr) => cr['code']?.toString() == completionCriteriaCode) ? completionCriteriaCode : null,
              isDense: true,
              isExpanded: true,
              decoration: InputDecoration(labelText: 'Completion Criteria *', filled: true, fillColor: p.surfaceAlt, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
              items: criteriaList.map((cr) => DropdownMenuItem(value: cr['code']?.toString(), child: Text(cr['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) => setSt(() => completionCriteriaCode = v ?? completionCriteriaCode),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: xpCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'XP Reward *',
                isDense: true,
                filled: true,
                fillColor: p.surfaceAlt,
                prefixIcon: const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 18),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        );

        final optionsCol = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Additional Options', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 6),
            compactCheckRow('Allow comments / discussion', 'Enable student comments and lesson discussions', allowComments, (v) => setSt(() => allowComments = v)),
            compactCheckRow('Allow student notes', 'Let students save timestamped personal study notes', allowNotes, (v) => setSt(() => allowNotes = v)),
            compactCheckRow('Allow bookmarks', 'Let students bookmark this lesson for quick revision', allowBookmarks, (v) => setSt(() => allowBookmarks = v)),
            compactCheckRow('Allow downloads', 'Allow downloading attached resources or media offline', allowDownloads, (v) => setSt(() => allowDownloads = v)),
            compactCheckRow('Set as preview (free) lesson', 'Allow non-enrolled visitors to preview this lesson', isFreePreview, (v) => setSt(() => isFreePreview = v)),
          ],
        );

        final prereqCol = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    'Prerequisite Lesson',
                    style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Require learners to finish a previous lesson before unlocking this one',
                  child: Icon(Icons.info_outline_rounded, size: 13.5, color: p.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 6),
            AppSearchableDropdownFormField<String?>.fromMenuItems(
              key: ValueKey('les_prereq_${prereqTopicId ?? 'none'}'),
              initialValue: siblingLessons.any((l) => l['id']?.toString() == prereqTopicId) ? prereqTopicId : null,
              isDense: true,
              allowClear: true,
              decoration: InputDecoration(
                hintText: 'Select a lesson (optional)',
                filled: true,
                fillColor: p.surfaceAlt,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('No Prerequisite')),
                ...siblingLessons
                    .where((l) => l['id']?.toString() != existingLesson?['id']?.toString())
                    .map((l) => DropdownMenuItem(value: l['id']?.toString(), child: Text(l['title']?.toString() ?? '', overflow: TextOverflow.ellipsis))),
              ],
              onChanged: (v) => setSt(() => prereqTopicId = v),
            ),
          ],
        );

        final leftDetails = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lesson Details', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
            const SizedBox(height: 10),
            TextField(
              controller: titleCtrl,
              decoration: InputDecoration(labelText: 'Lesson Title *', isDense: true, filled: true, fillColor: p.surfaceAlt, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (_, rowC) {
                final typeField = AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('les_type_$activeType'),
                  initialValue: lessonTypes.any((l) => l['code']?.toString().toLowerCase() == activeType) ? activeType : null,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Lesson Type *', filled: true, fillColor: p.surfaceAlt, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: lessonTypes.map((l) => DropdownMenuItem(value: l['code']?.toString().toLowerCase(), child: Text(l['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setSt(() {
                        activeType = v;
                        completionCriteriaCode = defaultCriteriaFor(v);
                      });
                    }
                  },
                );
                final durBox = _StepperBox(
                  p: p,
                  label: '$estMins mins',
                  onMinus: estMins > 1 ? () => setSt(() => estMins -= 1) : null,
                  onPlus: () => setSt(() => estMins += 1),
                );
                final ordBox = _StepperBox(
                  p: p,
                  label: '#$seqOrder',
                  onMinus: seqOrder > 1 ? () => setSt(() => seqOrder--) : null,
                  onPlus: () => setSt(() => seqOrder++),
                );
                if (rowC.maxWidth >= 340) {
                  return Row(
                    children: [
                      Expanded(flex: 5, child: typeField),
                      const SizedBox(width: 8),
                      Expanded(flex: 4, child: durBox),
                      const SizedBox(width: 8),
                      SizedBox(width: 88, child: ordBox),
                    ],
                  );
                }
                return Column(
                  children: [
                    typeField,
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(flex: 3, child: durBox),
                        const SizedBox(width: 8),
                        Expanded(flex: 2, child: ordBox),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Text('Lesson Description', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
            const SizedBox(height: 6),
            Container(
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(alpha: 0.7),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                      border: Border(bottom: BorderSide(color: p.border)),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          descMiniBtn(Text('B', style: TextStyle(color: p.text, fontWeight: FontWeight.w900, fontSize: 12.5)), 'Bold', () => applyDescFmt('**', '**', 'bold')),
                          descMiniBtn(Text('I', style: TextStyle(color: p.text, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, fontSize: 12.5)), 'Italic', () => applyDescFmt('*', '*', 'italic')),
                          descMiniBtn(Text('U', style: TextStyle(color: p.text, decoration: TextDecoration.underline, fontWeight: FontWeight.w700, fontSize: 12.5)), 'Underline', () => applyDescFmt('<u>', '</u>', 'underline')),
                          Container(width: 1, height: 14, margin: const EdgeInsets.symmetric(horizontal: 4), color: p.border),
                          descMiniBtn(Icon(Icons.format_list_bulleted_rounded, size: 15, color: p.textMuted), 'Bulleted list', () => applyDescFmt('\n- ', '', 'item')),
                          descMiniBtn(Icon(Icons.format_list_numbered_rounded, size: 15, color: p.textMuted), 'Numbered list', () => applyDescFmt('\n1. ', '', 'item')),
                          Container(width: 1, height: 14, margin: const EdgeInsets.symmetric(horizontal: 4), color: p.border),
                          descMiniBtn(Icon(Icons.link_rounded, size: 15, color: p.textMuted), 'Insert link', () => applyDescFmt('[', '](https://)', 'link')),
                          descMiniBtn(Icon(Icons.image_outlined, size: 15, color: p.textMuted), 'Insert image', () => applyDescFmt('![', '](https://)', 'image')),
                          descMiniBtn(Icon(Icons.table_chart_outlined, size: 14.5, color: p.textMuted), 'Insert table', () => applyDescFmt('\n| Col A | Col B |\n| --- | --- |\n| ', ' | Val |\n', 'Item')),
                        ],
                      ),
                    ),
                  ),
                  TextField(
                    controller: descCtrl,
                    maxLines: 3,
                    minLines: 3,
                    style: TextStyle(color: p.text, fontSize: 12.5, height: 1.4),
                    decoration: InputDecoration(
                      hintText: 'Summarize what learners will master in this lesson...',
                      hintStyle: TextStyle(color: p.textMuted, fontSize: 12),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.all(11),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (_, lc) {
                if (lc.maxWidth >= 380) {
                  return Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 5, child: learningCol),
                          const SizedBox(width: 12),
                          Expanded(flex: 5, child: criteriaAndXpCol),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 5, child: optionsCol),
                          if (siblingLessons.isNotEmpty) ...[
                            const SizedBox(width: 12),
                            Expanded(flex: 5, child: prereqCol),
                          ],
                        ],
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    learningCol,
                    const SizedBox(height: 10),
                    criteriaAndXpCol,
                    const SizedBox(height: 12),
                    optionsCol,
                    if (siblingLessons.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      prereqCol,
                    ],
                  ],
                );
              },
            ),
          ],
        );

        Future<void> submitLesson({required bool isDraft, required bool addAnother, required bool openPreview}) async {
          if (titleCtrl.text.trim().isEmpty) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Please enter a Lesson Title')));
            return;
          }
          setSt(() => saving = true);
          try {
            // If quiz built from Question Bank selections, create linked exams paper via QB bridge first
            if (activeType == 'quiz' && quizSourceMode == 'qb' && selectedQbIds.isNotEmpty) {
              final qRes = await api.runQuizBridgeOp('create_quiz_from_qb', payload: {
                'course_id': courseId,
                'subject_id': subjectId,
                'title': titleCtrl.text.trim().isEmpty ? quizTitleCtrl.text.trim() : titleCtrl.text.trim(),
                'duration_minutes': int.tryParse(quizDurationCtrl.text) ?? 15,
                'passing_marks': int.tryParse(quizPassCtrl.text) ?? 40,
                'xp_reward': int.tryParse(xpCtrl.text) ?? 75,
                'shuffle_questions': quizShuffleQ,
                'shuffle_options': quizShuffleOpt,
                'question_bank_ids': selectedQbIds.toList(),
              });
              attachedExamId = qRes['exam_id']?.toString();
            }

            final saved = await api.runCurriculumOp('save_lesson_full', {
              'course_id': courseId,
              'chapter_id': chapterId,
              if (existingLesson != null) 'topic_id': existingLesson['id'],
              'title': titleCtrl.text.trim(),
              'lesson_code': codeCtrl.text.trim(),
              'lesson_type': activeType,
              'duration_minutes': estMins,
              'topic_order': seqOrder,
              'summary': descCtrl.text.trim(),
              'content': contentCtrl.text,
              'media_url': mediaCtrl.text.trim(),
              'thumbnail_url': thumbCtrl.text.trim(),
              'captions_url': captionsCtrl.text.trim(),
              'exam_id': attachedExamId,
              'xp_reward': int.tryParse(xpCtrl.text) ?? 50,
              'completion_criteria': {'code': completionCriteriaCode, 'min_watch_pct': 90, 'min_scroll_pct': 90},
              'video_settings': {'quality': videoQuality, 'source_mode': videoSourceMode},
              'pdf_settings': {
                'display_mode': pdfDisplayMode,
                'default_zoom': pdfDefaultZoom,
                'allow_print': pdfAllowPrint,
                'show_thumbnails': pdfShowThumbnails,
                'fullscreen_default': pdfFullscreenDefault,
                'page_range': pageRangeCtrl.text.trim(),
              },
              'quiz_settings': {
                'duration_minutes': int.tryParse(quizDurationCtrl.text) ?? 15,
                'passing_pct': int.tryParse(quizPassCtrl.text) ?? 40,
                'max_attempts': int.tryParse(quizAttemptsCtrl.text) ?? 3,
                'shuffle_questions': quizShuffleQ,
                'shuffle_options': quizShuffleOpt,
                'show_explanations': quizShowExp,
              },
              'slides_json': slidesList,
              'interactive_config': {
                'source_mode': interactiveSourceMode,
                'interactive_type': interactiveTypeCode,
                'launch_mode': interactiveLaunchMode,
                'completion_rule': interactiveCompletionRule,
                'viewport_size': interactiveViewport,
                'allow_fullscreen': interactiveAllowFullscreen,
                'track_xapi': interactiveTrackXapi,
                'allow_reload': interactiveAllowReload,
                'show_instructions': interactiveShowInstructions,
                'blocks': interactiveBlocks,
              },
              'learning_outcomes': outcomesCtrl.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
              'key_takeaways': takeawaysCtrl.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
              'allow_comments': allowComments,
              'allow_notes': allowNotes,
              'allow_bookmarks': allowBookmarks,
              'allow_downloads': allowDownloads,
              'is_free_preview': isFreePreview,
              'award_xp': awardXp,
              'track_completion': trackCompletion,
              'is_active': isActive,
              'is_published': !isDraft,
              'unlock_after_topic_id': prereqTopicId,
            });

            if (openPreview && ctx.mounted) {
              setSt(() => saving = false);
              await showDialog(
                context: ctx,
                builder: (pCtx) => AlertDialog(
                  insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                  backgroundColor: p.surface,
                  title: Text('Student Lesson Preview (${activeType.toUpperCase()})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                  content: SizedBox(
                    width: math.min(680.0, MediaQuery.sizeOf(pCtx).width - 80),
                    height: math.min(440.0, MediaQuery.sizeOf(pCtx).height * 0.68),
                    child: SingleChildScrollView(
                      child: activeType == 'text'
                          ? LmsTextLessonPlayer(
                              lesson: {'title': titleCtrl.text, 'content': contentCtrl.text, 'xp_reward': int.tryParse(xpCtrl.text) ?? 50, 'key_takeaways': takeawaysCtrl.text.split('\n').where((s) => s.trim().isNotEmpty).toList()},
                              progress: const {'completed': false},
                              onSaveProgress: ({positionSec = 0, lastPage = 0, lastSlide = 0, scrollPct = 0, timeDeltaSec = 0, markComplete = false}) async {},
                              onBookmark: () {},
                              onHighlightOrNote: ({highlightText, sectionAnchor}) {},
                            )
                          : ListTile(
                              title: Text(titleCtrl.text, style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                              subtitle: Text('${activeType.toUpperCase()} • $estMins min • +${xpCtrl.text} XP\n${descCtrl.text}\nMedia/Exam: ${attachedExamId ?? mediaCtrl.text}'),
                            ),
                    ),
                  ),
                  actions: [TextButton(onPressed: () => Navigator.pop(pCtx), child: const Text('Close Preview'))],
                ),
              );
              return;
            }

            if (!ctx.mounted) return;
            if (addAnother) {
              titleCtrl.clear();
              descCtrl.clear();
              contentCtrl.clear();
              mediaCtrl.clear();
              selectedQbIds.clear();
              setSt(() {
                seqOrder++;
                codeCtrl.text = 'LES-$seqOrder';
                saving = false;
              });
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('Saved "${saved['topic_id']}"! Ready for next lesson.')));
              return;
            }
            Navigator.pop(ctx, true);
          } catch (e) {
            if (!ctx.mounted) return;
            setSt(() => saving = false);
            ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
          }
        }

        return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          titlePadding: const EdgeInsets.fromLTRB(22, 16, 14, 10),
          title: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: Icon(Icons.play_lesson_outlined, color: p.primary, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(existingLesson == null ? 'Create New Lesson' : 'Edit Lesson', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
                        Text(
                          '${existingLesson == null ? 'Add a new lesson to' : 'Editing in'} $chapterTitle',
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx, false)),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: p.border),
            ],
          ),
          contentPadding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
          content: SizedBox(
            width: isWide ? 1080 : (sz.width * 0.92).clamp(320, 740),
            height: sz.height * 0.72,
            child: SingleChildScrollView(
              child: isWide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 46, child: leftDetails),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 54,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Lesson Content', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
                              const SizedBox(height: 8),
                              buildTypePills(),
                              const SizedBox(height: 12),
                              buildTypeSpecificEditor(),
                            ],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        leftDetails,
                        const Divider(height: 24),
                        Text('Lesson Content', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
                        const SizedBox(height: 8),
                        buildTypePills(),
                        const SizedBox(height: 12),
                        buildTypeSpecificEditor(),
                      ],
                    ),
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
          actions: [
            OutlinedButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: p.border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Cancel'),
            ),
            TextButton.icon(onPressed: saving ? null : () => submitLesson(isDraft: false, addAnother: false, openPreview: true), icon: const Icon(Icons.visibility_outlined, size: 17), label: const Text('Preview')),
            OutlinedButton.icon(
              onPressed: saving ? null : () => submitLesson(isDraft: true, addAnother: false, openPreview: false),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: p.border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.save_outlined, size: 17),
              label: const Text('Save as Draft'),
            ),
            if (existingLesson == null)
              OutlinedButton.icon(
                onPressed: saving ? null : () => submitLesson(isDraft: false, addAnother: true, openPreview: false),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: p.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create & Add Another'),
              ),
            ElevatedButton.icon(
              onPressed: saving ? null : () => submitLesson(isDraft: false, addAnother: false, openPreview: false),
              style: ElevatedButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: saving ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_rounded, size: 17),
              label: Text(existingLesson == null ? 'Create Lesson' : 'Save Lesson', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    ),
  );
}

/// Modal to pick existing lessons from Content Library and attach into a Module.
Future<bool?> showImportExistingLessonsDialog(
  BuildContext context, {
  required String courseId,
  required String chapterId,
}) async {
  final p = LmsPalette.of(context);
  final api = LmsApiService.instance;
  final searchCtrl = TextEditingController();
  List<Map<String, dynamic>> lessons = [];
  final selectedIds = <String>{};
  bool loading = true;

  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (c, setSt) {
        if (loading) {
          api.runContentLibraryOp('list_lessons', payload: {'search': searchCtrl.text}).then((res) {
            if (!ctx.mounted) return;
            setSt(() {
              lessons = ((res['lessons'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
              loading = false;
            });
          });
        }
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Add Existing Lessons from Content Library', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(620.0, MediaQuery.sizeOf(c).width - 80),
            height: math.min(400.0, MediaQuery.sizeOf(c).height * 0.65),
            child: Column(
              children: [
                TextField(
                  controller: searchCtrl,
                  onSubmitted: (_) => setSt(() => loading = true),
                  decoration: InputDecoration(
                    hintText: 'Search lessons across courses...',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                          itemCount: lessons.length,
                          itemBuilder: (_, i) {
                            final l = lessons[i];
                            final id = l['id'].toString();
                            return CheckboxListTile(
                              dense: true,
                              value: selectedIds.contains(id),
                              onChanged: (v) => setSt(() => v == true ? selectedIds.add(id) : selectedIds.remove(id)),
                              title: Text(l['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                              subtitle: Text('${l['course_title']} • ${l['lesson_type'].toString().toUpperCase()} • ${l['duration_minutes']} min', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: selectedIds.isEmpty
                  ? null
                  : () async {
                      await api.runCurriculumOp('import_existing_lessons', {'chapter_id': chapterId, 'source_topic_ids': selectedIds.toList()});
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              child: Text('Import (${selectedIds.length})'),
            ),
          ],
        );
      },
    ),
  );
}

/// Modal to import complete modules/curriculum from another existing course.
Future<bool?> showImportCourseCurriculumDialog(
  BuildContext context, {
  required String targetCourseId,
}) async {
  final p = LmsPalette.of(context);
  final api = LmsApiService.instance;
  List<Map<String, dynamic>> courses = [];
  String? selectedCourseId;
  bool loading = true;

  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (c, setSt) {
        if (loading) {
          api.listStudioCourses(pageSize: 40).then((res) {
            if (!ctx.mounted) return;
            setSt(() {
              courses = ((res['items'] as List?) ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .where((x) => x['id'].toString() != targetCourseId)
                  .toList();
              loading = false;
            });
          });
        }
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Import Curriculum from Another Course', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(520.0, MediaQuery.sizeOf(c).width - 80),
            height: math.min(320.0, MediaQuery.sizeOf(c).height * 0.62),
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    itemCount: courses.length,
                    itemBuilder: (_, i) {
                      final cr = courses[i];
                      final cid = cr['id'].toString();
                      return ListTile(
                        selected: selectedCourseId == cid,
                        leading: Icon(selectedCourseId == cid ? Icons.radio_button_checked : Icons.radio_button_off, color: p.primary),
                        title: Text(cr['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        subtitle: Text('${cr['module_count']} modules • ${cr['lesson_count']} lessons • ${cr['subject_name']}'),
                        onTap: () => setSt(() => selectedCourseId = cid),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: selectedCourseId == null
                  ? null
                  : () async {
                      await api.runCurriculumOp('import_curriculum', {'course_id': targetCourseId, 'source_course_id': selectedCourseId});
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Import Modules'),
            ),
          ],
        );
      },
    ),
  );
}

class _ToolbarMiniBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final LmsPalette palette;
  final bool italic;
  const _ToolbarMiniBtn(this.label, this.onTap, this.palette, {this.italic = false});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: palette.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: palette.border)),
        child: Text(label, style: TextStyle(color: palette.text, fontWeight: FontWeight.w700, fontSize: 11.5, fontStyle: italic ? FontStyle.italic : FontStyle.normal)),
      ),
    );
  }
}

class _StepperBox extends StatelessWidget {
  final LmsPalette p;
  final String label;
  final VoidCallback? onMinus;
  final VoidCallback onPlus;
  const _StepperBox({required this.p, required this.label, this.onMinus, required this.onPlus});

  @override
  Widget build(BuildContext context) {
    Widget stepBtn(IconData icon, VoidCallback? onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: SizedBox(
        width: 24,
        height: 36,
        child: Icon(
          icon,
          size: 15,
          color: onTap == null ? p.textMuted.withValues(alpha: 0.4) : p.textMuted,
        ),
      ),
    );
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
      child: Row(
        children: [
          stepBtn(Icons.remove_rounded, onMinus),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
            ),
          ),
          stepBtn(Icons.add_rounded, onPlus),
        ],
      ),
    );
  }
}
