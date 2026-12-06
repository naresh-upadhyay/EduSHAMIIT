import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../theme/responsive_dialog_padding.dart';
import '../../../utils/download_helper.dart';
import '../services/lms_api_service.dart';
import 'lms_palette.dart';

/// 5-Tab Workspace Panel below the Lesson Player matching Screenshots 2 & 4:
/// Overview | Notes | Resources | Discussion | Q&A
class LmsPlayerBottomTabs extends StatefulWidget {
  final String courseId;
  final Map<String, dynamic> course;
  final Map<String, dynamic> lesson;
  final List<Map<String, dynamic>> resources;
  final List<Map<String, dynamic>> notes;
  final List<Map<String, dynamic>> discussions;
  final int activeTabIndex;
  final ValueChanged<int> onTabChanged;
  final VoidCallback onRefreshNotes;
  final VoidCallback onRefreshDiscussions;
  final ValueChanged<int> onJumpToTimestamp;

  const LmsPlayerBottomTabs({
    super.key,
    required this.courseId,
    required this.course,
    required this.lesson,
    required this.resources,
    required this.notes,
    required this.discussions,
    required this.activeTabIndex,
    required this.onTabChanged,
    required this.onRefreshNotes,
    required this.onRefreshDiscussions,
    required this.onJumpToTimestamp,
  });

  @override
  State<LmsPlayerBottomTabs> createState() => _LmsPlayerBottomTabsState();
}

class _LmsPlayerBottomTabsState extends State<LmsPlayerBottomTabs> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _noteSearchCtrl = TextEditingController();
  final TextEditingController _postTitleCtrl = TextEditingController();
  final TextEditingController _postBodyCtrl = TextEditingController();
  String _noteQuery = '';

  @override
  void dispose() {
    _noteSearchCtrl.dispose();
    _postTitleCtrl.dispose();
    _postBodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _showAddOrEditNoteDialog({Map<String, dynamic>? existing}) async {
    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? 'Lesson Note');
    final bodyCtrl = TextEditingController(text: existing?['note_text']?.toString() ?? '');
    bool isPinned = existing?['is_pinned'] == true;
    final p = LmsPalette.of(context);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: p.surface,
            title: Text(existing == null ? 'Add Personal Note' : 'Edit Note', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            content: SingleChildScrollView(
              child: SizedBox(
                width: math.min(420.0, MediaQuery.sizeOf(c).width - 64),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bodyCtrl,
                      maxLines: 4,
                      decoration: const InputDecoration(labelText: 'Note content...', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: isPinned,
                      onChanged: (v) => setSt(() => isPinned = v ?? false),
                      title: const Text('Pin this note to top'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (bodyCtrl.text.trim().isEmpty) return;
                  if (existing == null) {
                    await _api.createNote(
                      courseId: widget.courseId,
                      topicId: widget.lesson['id']?.toString(),
                      title: titleCtrl.text.trim(),
                      noteText: bodyCtrl.text.trim(),
                      isPinned: isPinned,
                    );
                  } else {
                    await _api.updateNote(
                      existing['id'].toString(),
                      title: titleCtrl.text.trim(),
                      noteText: bodyCtrl.text.trim(),
                      isPinned: isPinned,
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  widget.onRefreshNotes();
                },
                child: Text(existing == null ? 'Save Note' : 'Update Note'),
              ),
            ],
          ),
      ),
    );
  }

  Future<void> _exportNotes() async {
    final buf = StringBuffer('# ${widget.course['title']} — Personal Notes\n\n');
    for (final n in widget.notes) {
      buf.writeln('## ${n['title']}');
      if (n['highlight_text'] != null) buf.writeln('> ${n['highlight_text']}\n');
      buf.writeln('${n['note_text']}\n');
    }
    await getDownloadHelper().downloadBytes(
      Uint8List.fromList(utf8.encode(buf.toString())),
      '${widget.course['course_code'] ?? 'LMS'}_Notes.md',
    );
  }

  Future<void> _submitPost(String kind, {String? parentId}) async {
    final body = _postBodyCtrl.text.trim();
    if (body.isEmpty) return;
    try {
      await _api.createDiscussion(
        widget.courseId,
        topicId: widget.lesson['id']?.toString(),
        parentId: parentId,
        postKind: kind,
        title: parentId == null ? _postTitleCtrl.text.trim() : null,
        body: body,
      );
      _postTitleCtrl.clear();
      _postBodyCtrl.clear();
      widget.onRefreshDiscussions();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final ltype = (widget.lesson['lesson_type']?.toString() ?? 'text').toLowerCase();
    final tabs = [
      (Icons.article_outlined, ltype == 'text' ? 'Lesson Overview' : 'Overview'),
      (Icons.edit_note_rounded, 'Notes (${widget.notes.length})'),
      (Icons.folder_outlined, 'Resources (${widget.resources.length})'),
      (Icons.forum_outlined, 'Discussion'),
      (Icons.question_answer_outlined, 'Q&A'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: Row(
              children: List.generate(tabs.length, (i) {
                final active = widget.activeTabIndex == i;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => widget.onTabChanged(i),
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: active ? p.primaryGradient : null,
                        color: active ? null : p.surfaceAlt,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: active ? Colors.transparent : p.border),
                      ),
                      child: Row(
                        children: [
                          Icon(tabs[i].$1, size: 17, color: active ? Colors.white : p.textMuted),
                          const SizedBox(width: 6),
                          Text(tabs[i].$2, style: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: [
              _buildOverview(p),
              _buildNotes(p),
              _buildResources(p),
              _buildDiscussionOrQa(p, 'discussion'),
              _buildDiscussionOrQa(p, 'qa'),
            ][widget.activeTabIndex.clamp(0, 4)],
          ),
        ],
      ),
    );
  }

  Widget _buildOverview(LmsPalette p) {
    final outcomes = (widget.lesson['learning_outcomes'] as List? ?? widget.course['learning_objectives'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    final diagramUrl = LmsPalette.resolveUrl(widget.lesson['diagram_url']?.toString());

    return LayoutBuilder(
      builder: (ctx, c) {
        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('About this Lesson', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 6),
            Text(
              widget.lesson['summary']?.toString().isNotEmpty == true
                  ? widget.lesson['summary'].toString()
                  : (widget.course['description']?.toString() ?? ''),
              style: TextStyle(color: p.textMuted, fontSize: 13.5, height: 1.45),
            ),
            if (outcomes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.track_changes_rounded, color: p.primary, size: 18),
                        const SizedBox(width: 6),
                        Text('Learning Outcomes', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...outcomes.map((o) => Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.check_rounded, size: 16, color: p.success),
                              const SizedBox(width: 8),
                              Expanded(child: Text(o, style: TextStyle(color: p.text, fontSize: 13))),
                            ],
                          ),
                        )),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Instructor: ${widget.course['teacher_name'] ?? 'Faculty'}  •  Criteria: Complete all lessons & assessments',
              style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        );

        if (c.maxWidth < 620 || diagramUrl.isEmpty) return left;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: left),
            const SizedBox(width: 14),
            Expanded(
              flex: 2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(diagramUrl, height: 165, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildNotes(LmsPalette p) {
    final filtered = widget.notes
        .where((n) => _noteQuery.isEmpty || (n['title']?.toString() ?? '').toLowerCase().contains(_noteQuery) || (n['note_text']?.toString() ?? '').toLowerCase().contains(_noteQuery))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 240,
              child: TextField(
                controller: _noteSearchCtrl,
                onChanged: (v) => setState(() => _noteQuery = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Search your notes...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(onPressed: _exportNotes, icon: const Icon(Icons.download_rounded, size: 16), label: const Text('Export Notes')),
                ElevatedButton.icon(
                  onPressed: () => _showAddOrEditNoteDialog(),
                  style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('Add Note'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          Text('No personal notes saved for this course yet. Click Add Note or highlight a section while reading.', style: TextStyle(color: p.textMuted))
        else
          ...filtered.map((n) {
            final ts = n['video_timestamp_sec'] as num?;
            return Card(
              elevation: 0,
              color: p.surfaceAlt,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: p.border)),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (n['is_pinned'] == true) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.push_pin_rounded, size: 15, color: p.warning)),
                        Expanded(child: Text(n['title']?.toString() ?? 'Note', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                        if (ts != null)
                          TextButton(
                            onPressed: () => widget.onJumpToTimestamp(ts.toInt()),
                            child: Text('@ ${LmsPalette.formatSecondsClock(ts.toInt())}'),
                          ),
                        IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _showAddOrEditNoteDialog(existing: n)),
                        IconButton(
                          icon: Icon(Icons.delete_outline_rounded, size: 17, color: p.danger),
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Delete Note?'),
                                content: const Text('This removes your personal note permanently.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                  ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                                ],
                              ),
                            );
                            if (ok == true) {
                              await _api.deleteNote(n['id'].toString());
                              widget.onRefreshNotes();
                            }
                          },
                        ),
                      ],
                    ),
                    if (n['highlight_text'] != null && n['highlight_text'].toString().isNotEmpty)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: const Color(0xFFFEF08A).withValues(alpha: 0.35), borderRadius: BorderRadius.circular(6)),
                        child: Text(n['highlight_text'].toString(), style: TextStyle(color: p.text, fontStyle: FontStyle.italic, fontSize: 12.5)),
                      ),
                    Text(n['note_text']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 13.5)),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildResources(LmsPalette p) {
    if (widget.resources.isEmpty) {
      return Text('No downloadable resources attached yet.', style: TextStyle(color: p.textMuted));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 520;
        return Column(
          children: widget.resources.map((r) {
            final sizeMb = ((r['file_size_bytes'] as num?)?.toDouble() ?? 0) / (1024 * 1024);
            final url = LmsPalette.resolveUrl(r['file_url']?.toString());
            final downloadBtn = r['is_downloadable'] == true && url.isNotEmpty
                ? ElevatedButton.icon(
                    onPressed: () => _api.downloadResourceFile(url, r['file_name']?.toString() ?? 'resource.pdf'),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download'),
                  )
                : null;
            if (!isNarrow) {
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                leading: CircleAvatar(
                  backgroundColor: p.primary.withValues(alpha: 0.12),
                  child: Icon(r['resource_type'] == 'image' ? Icons.image_rounded : Icons.picture_as_pdf_rounded, color: p.primary),
                ),
                title: Text(r['title']?.toString() ?? 'Resource', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                subtitle: Text(
                  '${r['description'] ?? ''} • ${(r['resource_type'] ?? '').toString().toUpperCase()}${sizeMb > 0 ? ' • ${sizeMb.toStringAsFixed(1)} MB' : ''}',
                  style: TextStyle(color: p.textMuted, fontSize: 12),
                ),
                trailing: downloadBtn,
              );
            }
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: p.primary.withValues(alpha: 0.12),
                        child: Icon(r['resource_type'] == 'image' ? Icons.image_rounded : Icons.picture_as_pdf_rounded, color: p.primary, size: 18),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r['title']?.toString() ?? 'Resource', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                            const SizedBox(height: 2),
                            Text(
                              '${r['description'] ?? ''} • ${(r['resource_type'] ?? '').toString().toUpperCase()}${sizeMb > 0 ? ' • ${sizeMb.toStringAsFixed(1)} MB' : ''}',
                              style: TextStyle(color: p.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (downloadBtn != null) ...[
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerRight, child: downloadBtn),
                  ],
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _buildDiscussionOrQa(LmsPalette p, String kind) {
    final list = widget.discussions.where((d) => (d['post_kind']?.toString() ?? 'discussion') == kind).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 500;
        final bodyField = TextField(
          controller: _postBodyCtrl,
          maxLines: isNarrow ? 2 : 1,
          decoration: InputDecoration(
            hintText: kind == 'qa' ? 'Ask your teacher a question about this lesson...' : 'Share insights or thoughts with your class...',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
        final submitBtn = ElevatedButton(
          onPressed: () => _submitPost(kind),
          style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
          child: Text(kind == 'qa' ? 'Ask Question' : 'Post'),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _postTitleCtrl,
              decoration: InputDecoration(
                labelText: kind == 'qa' ? 'Question Subject' : 'Discussion Topic',
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 8),
            if (isNarrow) ...[
              bodyField,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: submitBtn),
            ] else
              Row(
                children: [
                  Expanded(child: bodyField),
                  const SizedBox(width: 8),
                  submitBtn,
                ],
              ),
            const SizedBox(height: 14),
            if (list.isEmpty)
              Text(kind == 'qa' ? 'No questions yet. Ask the first question above!' : 'No discussion posts yet.', style: TextStyle(color: p.textMuted))
            else
              ...list.map((d) {
                final replies = (d['replies'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (d['is_pinned'] == true) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.push_pin_rounded, size: 15, color: p.primary)),
                              Flexible(
                                child: Text(
                                  d['title']?.toString().isNotEmpty == true ? d['title'].toString() : '${d['author_name']}',
                                  style: TextStyle(color: p.text, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                          Text('${d['author_name']} • ${d['author_role']}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(d['body']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 13.5)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              await _api.reactDiscussion(d['id'].toString(), 'like');
                              widget.onRefreshDiscussions();
                            },
                            icon: Icon(d['i_liked'] == true ? Icons.thumb_up_rounded : Icons.thumb_up_outlined, size: 15),
                            label: Text('Like (${d['likes_count'] ?? 0})'),
                          ),
                          if (kind == 'qa')
                            TextButton.icon(
                              onPressed: () async {
                                await _api.reactDiscussion(d['id'].toString(), 'useful');
                                widget.onRefreshDiscussions();
                              },
                              icon: Icon(d['i_marked_useful'] == true ? Icons.verified_rounded : Icons.verified_outlined, size: 15),
                              label: Text('Useful (${d['useful_count'] ?? 0})'),
                            ),
                          TextButton.icon(
                            onPressed: () async {
                              final replyCtrl = TextEditingController();
                              await showDialog(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  insetPadding: const ResponsiveInsetPadding(),
                                  title: const Text('Write Reply'),
                                    content: TextField(controller: replyCtrl, maxLines: 3, decoration: const InputDecoration(border: OutlineInputBorder())),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                                      ElevatedButton(
                                        onPressed: () async {
                                          if (replyCtrl.text.trim().isEmpty) return;
                                          await _api.createDiscussion(widget.courseId, parentId: d['id'].toString(), postKind: kind, body: replyCtrl.text.trim());
                                          if (ctx.mounted) Navigator.pop(ctx);
                                          widget.onRefreshDiscussions();
                                        },
                                        child: const Text('Reply'),
                                      ),
                                  ],
                                ),
                              );
                            },
                            icon: const Icon(Icons.reply_rounded, size: 15),
                            label: const Text('Reply'),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              await _api.reactDiscussion(d['id'].toString(), 'report', reason: 'Inappropriate content');
                              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reported for moderation')));
                            },
                            icon: Icon(Icons.flag_outlined, size: 14, color: p.textMuted),
                            label: Text('Report', style: TextStyle(color: p.textMuted, fontSize: 12)),
                          ),
                          if (d['can_edit'] == true)
                            TextButton(
                              onPressed: () async {
                                await _api.deleteDiscussion(d['id'].toString());
                                widget.onRefreshDiscussions();
                              },
                              child: Text('Delete', style: TextStyle(color: p.danger, fontSize: 12)),
                            ),
                        ],
                      ),
                      if (replies.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 16, top: 6),
                          child: Column(
                            children: replies
                                .map((rep) => Container(
                                      width: double.infinity,
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('${rep['author_name']} (${rep['author_role']})', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12)),
                                          const SizedBox(height: 2),
                                          Text(rep['body']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 13)),
                                        ],
                                      ),
                                    ))
                                .toList(),
                          ),
                        ),
                    ],
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}
