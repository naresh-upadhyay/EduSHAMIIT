import 'dart:async';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:edu_shamiit_core/utils/digital_media_player_helper.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_lesson_players.dart';
import '../widgets/lms_palette.dart';
import 'lms_course_editor_screen.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 1: Enterprise Centralized Content Library
/// Features: Lookup-backed Filters, Multi-course Link Reuse (Zero physical file duplication),
/// Multi-file Upload Queue + Cancel/Retry, Non-destructive Version History, Usage Tracking & Multimedia Preview.
class StudioContentLibraryV2View extends StatefulWidget {
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final VoidCallback? onDataChanged;

  const StudioContentLibraryV2View({
    super.key,
    required this.filters,
    this.courseRoutePrefix = '/teacher/lms/courses',
    this.onDataChanged,
  });

  /// Reusable selector invoked from Course/Lesson editors to attach an existing library asset without re-uploading.
  static Future<Map<String, dynamic>?> pickLibraryResource(
    BuildContext context,
    Map<String, dynamic> filters, {
    String? initialResourceType,
  }) async {
    final p = LmsPalette.of(context);
    final api = LmsApiService.instance;
    String search = '';
    String? resType = initialResourceType;
    bool loading = true;
    List<Map<String, dynamic>> items = [];
    bool initialized = false;

    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) {
          Future<void> load() async {
            setSt(() => loading = true);
            try {
              final data = await api.runContentLibraryV2Op(
                'overview',
                payload: {
                  'search': search,
                  if (resType != null && resType!.isNotEmpty)
                    'resource_type': resType,
                  'page': 1,
                  'page_size': 30,
                },
              );
              if (!c.mounted) return;
              setSt(() {
                items = ((data['items'] as List?) ?? [])
                    .map((e) => Map<String, dynamic>.from(e as Map))
                    .toList();
                loading = false;
              });
            } catch (_) {
              if (c.mounted) setSt(() => loading = false);
            }
          }

          if (!initialized) {
            initialized = true;
            Future.microtask(load);
          }

          final rTypes = (filters['resource_types'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            backgroundColor: p.surface,
            title: Text('Select Resource from Content Library',
                style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            content: SizedBox(
              width: math.min(680.0, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(460.0, MediaQuery.sizeOf(ctx).height * 0.68),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          onChanged: (v) {
                            search = v;
                            load();
                          },
                          decoration: InputDecoration(
                            hintText: 'Search Content Library resources...',
                            isDense: true,
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 18),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: AppSearchableDropdownFormField<
                            String?>.fromMenuItems(
                          key: ValueKey('pick_rt_${resType ?? 'all'}'),
                          initialValue: resType,
                          isDense: true,
                          isExpanded: true,
                          allowClear: true,
                          decoration: InputDecoration(
                              labelText: 'Type',
                              isDense: true,
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10))),
                          items: [
                            const DropdownMenuItem(
                                value: null, child: Text('All Types')),
                            ...rTypes.map((rt) => DropdownMenuItem(
                                value: rt['code']?.toString(),
                                child: Text(rt['label']?.toString() ?? ''))),
                          ],
                          onChanged: (v) {
                            resType = v;
                            load();
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : items.isEmpty
                            ? Center(
                                child: Text('No matching resources found.',
                                    style: TextStyle(color: p.textMuted)))
                            : ListView.separated(
                                itemCount: items.length,
                                separatorBuilder: (_, __) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final it = items[i];
                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor:
                                          p.primary.withValues(alpha: 0.12),
                                      child: Icon(
                                          _iconForType(
                                              it['resource_type']?.toString() ??
                                                  ''),
                                          color: p.primary,
                                          size: 19),
                                    ),
                                    title: Text(it['title']?.toString() ?? '',
                                        style: TextStyle(
                                            color: p.text,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5)),
                                    subtitle: Text(
                                      '${it['resource_type']?.toString().toUpperCase()} • ${_fmtBytes((it['file_size_bytes'] as num?)?.toInt() ?? 0)} • Used in ${it['usage_count'] ?? 0} lessons',
                                      style: TextStyle(
                                          color: p.textMuted, fontSize: 11.5),
                                    ),
                                    trailing: ElevatedButton(
                                      onPressed: () => Navigator.pop(ctx, it),
                                      style: ElevatedButton.styleFrom(
                                          backgroundColor: p.primary,
                                          foregroundColor: Colors.white),
                                      child: const Text('Select & Link'),
                                    ),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'))
            ],
          );
        },
      ),
    );
  }

  static IconData _iconForType(String t) {
    switch (t.toLowerCase()) {
      case 'video':
        return Icons.play_circle_fill_rounded;
      case 'image':
        return Icons.image_outlined;
      case 'audio':
        return Icons.headphones_rounded;
      case 'presentation':
        return Icons.slideshow_rounded;
      case 'interactive':
      case 'scorm_xapi':
        return Icons.code_rounded;
      default:
        return Icons.picture_as_pdf_rounded;
    }
  }

  static String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  State<StudioContentLibraryV2View> createState() =>
      _StudioContentLibraryV2ViewState();
}

class _StudioContentLibraryV2ViewState
    extends State<StudioContentLibraryV2View> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  String? _error;
  bool _gridMode = false;
  String _tab = 'all';
  String _sort = 'recently_added';
  String? _sortBy;
  bool _sortAsc = false;
  int _page = 1;
  final int _pageSize = 12;
  int _total = 0;

  // Lookup-backed Filters
  String? _academicSession;
  String? _courseId;
  String? _subjectId;
  String? _chapterId;
  String? _topicId;
  String? _categoryCode;
  String? _uploadedBy;
  String? _reviewStatus;
  String _tagQuery = '';
  final Set<String> _selectedTypes = {};
  final Set<String> _selectedStatuses = {};
  final Set<String> _selectedIds = {};

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildFilterPayload() => {
        'tab': _tab,
        'search': _searchCtrl.text.trim(),
        'sort': _sort,
        if (_sortBy != null) 'sort_by': _sortBy,
        if (_sortBy != null) 'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        if (_sortBy != null) 'sort_order': _sortAsc ? 'ASC' : 'DESC',
        'page': _page,
        'page_size': _pageSize,
        if (_academicSession != null) 'academic_session': _academicSession,
        if (_courseId != null) 'course_id': _courseId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_chapterId != null) 'chapter_id': _chapterId,
        if (_topicId != null) 'topic_id': _topicId,
        if (_categoryCode != null) 'category_code': _categoryCode,
        if (_uploadedBy != null) 'uploaded_by': _uploadedBy,
        if (_reviewStatus != null) 'review_status': _reviewStatus,
        if (_tagQuery.trim().isNotEmpty) 'tag': _tagQuery.trim(),
        if (_selectedTypes.isNotEmpty)
          'resource_types': _selectedTypes.toList(),
        if (_selectedStatuses.isNotEmpty)
          'statuses': _selectedStatuses.toList(),
      };

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.runContentLibraryV2Op('overview',
          payload: _buildFilterPayload());
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(data['kpis'] as Map? ?? {});
        _items = ((data['items'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _total = (data['total'] as num?)?.toInt() ?? 0;
        _selectedIds
            .removeWhere((id) => !_items.any((e) => e['id']?.toString() == id));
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

  void _resetFilters() {
    setState(() {
      _academicSession = null;
      _courseId = null;
      _subjectId = null;
      _chapterId = null;
      _topicId = null;
      _categoryCode = null;
      _uploadedBy = null;
      _reviewStatus = null;
      _tagQuery = '';
      _selectedTypes.clear();
      _selectedStatuses.clear();
      _searchCtrl.clear();
      _page = 1;
    });
    _load();
  }

  Future<void> _openUploadDialog({bool bulk = false}) async {
    final res = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ContentLibraryUploadDialog(
        filters: widget.filters,
        initialMulti: bulk,
        api: _api,
      ),
    );
    if (res == true) {
      _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _openExternalUrlResourceDialog() async {
    final p = LmsPalette.of(context);
    final titleCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final rTypes = (widget.filters['resource_types'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    String resType = rTypes.isNotEmpty
        ? (rTypes.first['code']?.toString() ?? 'video')
        : 'video';
    String? subjectId;
    String? courseId;

    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Add External / Embedded Resource',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(500.0, MediaQuery.sizeOf(c).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Resource Title *',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Resource / Stream URL *',
                          hintText: 'https://...',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    key: ValueKey('ext_rt_$resType'),
                    initialValue: resType,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Content Type',
                        border: OutlineInputBorder()),
                    items: rTypes
                        .map((t) => DropdownMenuItem(
                            value: t['code'].toString(),
                            child: Text(t['label'].toString())))
                        .toList(),
                    onChanged: (v) => setSt(() => resType = v ?? resType),
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String?>.fromMenuItems(
                    key: ValueKey('ext_sub_${subjectId ?? 'none'}'),
                    initialValue: subjectId,
                    allowClear: true,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Subject (Optional)',
                        border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(
                          value: null, child: Text('All Subjects')),
                      ...subjects.map((s) => DropdownMenuItem(
                          value: s['id'].toString(),
                          child: Text(s['name'].toString())))
                    ],
                    onChanged: (v) => setSt(() => subjectId = v),
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String?>.fromMenuItems(
                    key: ValueKey('ext_crs_${courseId ?? 'none'}'),
                    initialValue: courseId,
                    allowClear: true,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'Link to Course (Optional)',
                        border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(
                          value: null, child: Text('Library Only (Unlinked)')),
                      ...courses.map((cr) => DropdownMenuItem(
                          value: cr['id'].toString(),
                          child: Text(cr['title'].toString(),
                              overflow: TextOverflow.ellipsis)))
                    ],
                    onChanged: (v) => setSt(() => courseId = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Save Resource'),
            ),
          ],
        ),
      ),
    );
    if (ok == true &&
        titleCtrl.text.trim().isNotEmpty &&
        urlCtrl.text.trim().isNotEmpty) {
      await _api.runContentLibraryV2Op('create_resource', payload: {
        'title': titleCtrl.text.trim(),
        'external_url': urlCtrl.text.trim(),
        'file_url': urlCtrl.text.trim(),
        'resource_type': resType,
        'subject_id': subjectId,
        'course_id': courseId,
        'description': descCtrl.text.trim(),
      });
      _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _openEditMetadata(Map<String, dynamic> item) async {
    final p = LmsPalette.of(context);
    final titleCtrl =
        TextEditingController(text: item['title']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: item['description']?.toString() ?? '');
    final tagsCtrl =
        TextEditingController(text: ((item['tags'] as List?) ?? []).join(', '));
    final copyCtrl = TextEditingController(
        text: item['copyright_attribution']?.toString() ?? '');

    final rCats = (widget.filters['resource_categories'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final statuses = (widget.filters['publication_statuses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final revStatuses = (widget.filters['review_statuses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final visibilities = (widget.filters['visibilities'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    String? cat = item['category_code']?.toString();
    if (cat != null && cat.isEmpty) cat = null;
    String pubSt = item['publication_status']?.toString() ?? 'published';
    String revSt = item['review_status']?.toString() ?? 'approved';
    String vis = item['visibility']?.toString() ?? 'shared';
    bool downloadable = item['is_downloadable'] == true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Edit Resource Metadata',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(520.0, MediaQuery.sizeOf(c).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Title *', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(
                      controller: descCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<
                            String?>.fromMenuItems(
                          key: ValueKey('em_cat_${cat ?? 'none'}'),
                          initialValue:
                              rCats.any((e) => e['code'] == cat) ? cat : null,
                          allowClear: true,
                          decoration: const InputDecoration(
                              labelText: 'Category',
                              border: OutlineInputBorder()),
                          items: [
                            const DropdownMenuItem(
                                value: null, child: Text('None')),
                            ...rCats.map((e) => DropdownMenuItem(
                                value: e['code'].toString(),
                                child: Text(e['label'].toString())))
                          ],
                          onChanged: (v) => setSt(() => cat = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdownFormField<
                            String>.fromMenuItems(
                          key: ValueKey('em_vis_$vis'),
                          initialValue:
                              visibilities.any((e) => e['code'] == vis)
                                  ? vis
                                  : null,
                          decoration: const InputDecoration(
                              labelText: 'Visibility',
                              border: OutlineInputBorder()),
                          items: visibilities
                              .map((e) => DropdownMenuItem(
                                  value: e['code'].toString(),
                                  child: Text(e['label'].toString())))
                              .toList(),
                          onChanged: (v) => setSt(() => vis = v ?? vis),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<
                            String>.fromMenuItems(
                          key: ValueKey('em_pub_$pubSt'),
                          initialValue: statuses.any((e) => e['code'] == pubSt)
                              ? pubSt
                              : null,
                          decoration: const InputDecoration(
                              labelText: 'Publication Status',
                              border: OutlineInputBorder()),
                          items: statuses
                              .map((e) => DropdownMenuItem(
                                  value: e['code'].toString(),
                                  child: Text(e['label'].toString())))
                              .toList(),
                          onChanged: (v) => setSt(() => pubSt = v ?? pubSt),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdownFormField<
                            String>.fromMenuItems(
                          key: ValueKey('em_rev_$revSt'),
                          initialValue:
                              revStatuses.any((e) => e['code'] == revSt)
                                  ? revSt
                                  : null,
                          decoration: const InputDecoration(
                              labelText: 'Review Status',
                              border: OutlineInputBorder()),
                          items: revStatuses
                              .map((e) => DropdownMenuItem(
                                  value: e['code'].toString(),
                                  child: Text(e['label'].toString())))
                              .toList(),
                          onChanged: (v) => setSt(() => revSt = v ?? revSt),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                      controller: tagsCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Tags (comma-separated)',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(
                      controller: copyCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Copyright / Attribution',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: downloadable,
                    title: Text('Allow Student Download',
                        style: TextStyle(
                            color: p.text,
                            fontWeight: FontWeight.w600,
                            fontSize: 13)),
                    onChanged: (v) => setSt(() => downloadable = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _api.runContentLibraryV2Op('update_resource', payload: {
        'resource_id': item['id'],
        'title': titleCtrl.text.trim(),
        'description': descCtrl.text.trim(),
        'category_code': cat,
        'publication_status': pubSt,
        'review_status': revSt,
        'visibility': vis,
        'tags': tagsCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        'copyright_attribution': copyCtrl.text.trim(),
        'is_downloadable': downloadable,
      });
      _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _previewResource(Map<String, dynamic> item) async {
    await _api.runContentLibraryV2Op('track_view', payload: {
      'resource_id': item['id']
    }).catchError((_) => <String, dynamic>{});
    if (!mounted) return;
    final p = LmsPalette.of(context);
    final rType =
        (item['resource_type']?.toString() ?? 'document').toLowerCase();
    final url = LmsPalette.resolveUrl(item['file_url']?.toString());
    final title = item['title']?.toString() ?? 'Resource Preview';

    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(
          width: math.min(880.0, MediaQuery.sizeOf(ctx).width - 32),
          height: math.min(600.0, MediaQuery.sizeOf(ctx).height * 0.88),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                child: Row(
                  children: [
                    Icon(StudioContentLibraryV2View._iconForType(rType),
                        color: p.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: TextStyle(
                                  color: p.text,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16),
                              overflow: TextOverflow.ellipsis),
                          Text(
                              '${rType.toUpperCase()} • ${StudioContentLibraryV2View._fmtBytes((item['file_size_bytes'] as num?)?.toInt() ?? 0)} • v${item['version_number'] ?? 1}',
                              style: TextStyle(
                                  color: p.textMuted, fontSize: 11.5)),
                        ],
                      ),
                    ),
                    if (item['is_downloadable'] == true && url.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () {
                          _api.runContentLibraryV2Op('track_download',
                              payload: {
                                'resource_id': item['id']
                              }).catchError((_) => <String, dynamic>{});
                          _api.downloadResourceFile(
                              url, item['file_name']?.toString() ?? 'resource');
                        },
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Download'),
                      ),
                    const SizedBox(width: 6),
                    IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: _buildPreviewBody(p, rType, url, item),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewBody(
      LmsPalette p, String rType, String url, Map<String, dynamic> item) {
    if (url.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, size: 48, color: p.warning),
            const SizedBox(height: 8),
            Text('No media URL or attached file for this resource.',
                style: TextStyle(color: p.textMuted)),
          ],
        ),
      );
    }
    if (rType == 'image' ||
        url.toLowerCase().endsWith('.png') ||
        url.toLowerCase().endsWith('.jpg') ||
        url.toLowerCase().endsWith('.jpeg')) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 4.0,
        child: Center(
          child: Image.network(url,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Text(
                  'Unable to render image ($url)',
                  style: TextStyle(color: p.textMuted))),
        ),
      );
    }
    if (rType == 'video' && LmsApiService.supportsEmbeddedWebMedia) {
      final viewKey = 'cl_vid_${item['id']}';
      registerDigitalVideoView(viewKey, url);
      return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: HtmlElementView(viewType: viewKey));
    }
    if (rType == 'audio' && LmsApiService.supportsEmbeddedWebMedia) {
      final viewKey = 'cl_aud_${item['id']}';
      registerDigitalAudioView(viewKey, url);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.graphic_eq_rounded, size: 56, color: p.primary),
          const SizedBox(height: 12),
          SizedBox(height: 64, child: HtmlElementView(viewType: viewKey)),
        ],
      );
    }
    if ((rType == 'document' || rType == 'pdf' || rType == 'presentation') &&
        LmsApiService.supportsEmbeddedWebMedia) {
      final viewKey = 'cl_pdf_${item['id']}';
      registerDigitalPdfView(viewKey, url);
      return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: HtmlElementView(viewType: viewKey));
    }
    return LmsRichContentBody(
      markdown:
          '### ${item['title']}\n\n${item['description'] ?? ''}\n\n**File:** `${item['file_name'] ?? url}`',
      palette: p,
    );
  }

  Future<void> _showUsageDialog(Map<String, dynamic> item) async {
    final p = LmsPalette.of(context);
    final res = await _api.runContentLibraryV2Op('usage_detail',
        payload: {'resource_id': item['id']});
    final usages = ((res['usages'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: p.surface,
        title: Text('Resource Usage: ${item['title']}',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(640.0, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(380.0, MediaQuery.sizeOf(ctx).height * 0.62),
          child: usages.isEmpty
              ? Center(
                  child: Text('Not linked to any courses or lessons yet.',
                      style: TextStyle(color: p.textMuted)))
              : ListView.separated(
                  itemCount: usages.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final u = usages[i];
                    return ListTile(
                      leading: CircleAvatar(
                          backgroundColor: p.primary.withValues(alpha: 0.12),
                          child: Icon(Icons.menu_book_rounded,
                              color: p.primary, size: 18)),
                      title: Text(
                          '${u['course_title']} > ${u['chapter_title']}',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      subtitle: Text(
                          'Lesson: ${u['topic_title']} • ${u['usage_type']} • Linked by ${u['linked_by']}',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              Navigator.of(context)
                                  .push(
                                    MaterialPageRoute(
                                      builder: (_) => LmsCourseEditorScreen(
                                        courseId: u['course_id'].toString(),
                                        filters: widget.filters,
                                        courseRoutePrefix:
                                            widget.courseRoutePrefix,
                                        initialTab: 1,
                                      ),
                                    ),
                                  )
                                  .then((_) => _load());
                            },
                            child: const Text('Open Editor'),
                          ),
                          IconButton(
                            tooltip: 'Unlink',
                            icon: Icon(Icons.link_off_rounded,
                                color: p.danger, size: 18),
                            onPressed: () async {
                              await _api.runContentLibraryV2Op(
                                  'unlink_from_lesson',
                                  payload: {
                                    'resource_id': item['id'],
                                    'link_id': u['link_id']
                                  });
                              if (ctx.mounted) Navigator.pop(ctx);
                              _load();
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        actions: [
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _openLinkToLessonsDialog([item['id'].toString()]);
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: p.primary, foregroundColor: Colors.white),
            icon: const Icon(Icons.add_link_rounded, size: 17),
            label: const Text('Link to Course / Lesson'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _showVersionHistoryDialog(Map<String, dynamic> item) async {
    final p = LmsPalette.of(context);
    final res = await _api.runContentLibraryV2Op('version_history',
        payload: {'resource_id': item['id']});
    final versions = ((res['versions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: p.surface,
        title: Text('Version History: ${item['title']}',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(580.0, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(360.0, MediaQuery.sizeOf(ctx).height * 0.62),
          child: versions.isEmpty
              ? Center(
                  child: Text('No historical versions recorded.',
                      style: TextStyle(color: p.textMuted)))
              : ListView.separated(
                  itemCount: versions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final v = versions[i];
                    final isCurrent = v['is_current'] == true;
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: (isCurrent ? p.success : p.primary)
                            .withValues(alpha: 0.14),
                        child: Text('v${v['version_number']}',
                            style: TextStyle(
                                color: isCurrent ? p.success : p.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12)),
                      ),
                      title: Text(
                          '${v['file_name']} (${StudioContentLibraryV2View._fmtBytes((v['file_size_bytes'] as num?)?.toInt() ?? 0)})',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      subtitle: Text(
                          '${v['notes']} • by ${v['uploaded_by']} on ${DateFormatter.formatDate(v['created_at'])}',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      trailing: isCurrent
                          ? LmsStatusBadge('Current', p.success)
                          : OutlinedButton(
                              onPressed: () async {
                                await _api.runContentLibraryV2Op(
                                    'restore_version',
                                    payload: {
                                      'resource_id': item['id'],
                                      'version_id': v['id']
                                    });
                                if (ctx.mounted) Navigator.pop(ctx);
                                _load();
                              },
                              child: const Text('Restore'),
                            ),
                    );
                  },
                ),
        ),
        actions: [
          ElevatedButton.icon(
            onPressed: () async {
              final picked =
                  await FilePicker.platform.pickFiles(withData: true);
              if (picked == null || picked.files.single.bytes == null) return;
              final f = picked.files.single;
              await _api.uploadContentLibraryResource(
                f.bytes!,
                f.name,
                fields: {
                  'replace_resource_id': item['id'].toString(),
                  'notes': 'Uploaded replacement file'
                },
              );
              if (ctx.mounted) Navigator.pop(ctx);
              _load();
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: p.primary, foregroundColor: Colors.white),
            icon: const Icon(Icons.upload_rounded, size: 17),
            label: const Text('Upload New Version'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _openLinkToLessonsDialog(List<String> resourceIds) async {
    final p = LmsPalette.of(context);
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final lessons = (widget.filters['lessons'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (courses.isEmpty) return;
    String courseId = courses.first['id'].toString();
    String? chapterId;
    String? topicId;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text(
              'Link ${resourceIds.length} Resource(s) to Course / Lesson',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(480.0, MediaQuery.sizeOf(c).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('lnk_c_$courseId'),
                  initialValue: courseId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: 'Target Course *',
                      border: OutlineInputBorder()),
                  items: courses
                      .map((cr) => DropdownMenuItem(
                          value: cr['id'].toString(),
                          child: Text(cr['title'].toString(),
                              overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) => setSt(() {
                    if (v != null) courseId = v;
                    chapterId = null;
                    topicId = null;
                  }),
                ),
                const SizedBox(height: 10),
                AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey('lnk_m_${courseId}_${chapterId ?? 'all'}'),
                  initialValue: chapterId,
                  isExpanded: true,
                  allowClear: true,
                  decoration: const InputDecoration(
                      labelText: 'Target Module (Optional)',
                      border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Entire Course')),
                    ...modules
                        .where((m) => m['course_id']?.toString() == courseId)
                        .map((m) => DropdownMenuItem(
                            value: m['id'].toString(),
                            child: Text(m['title'].toString(),
                                overflow: TextOverflow.ellipsis))),
                  ],
                  onChanged: (v) => setSt(() {
                    chapterId = v;
                    topicId = null;
                  }),
                ),
                const SizedBox(height: 10),
                AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey(
                      'lnk_l_${chapterId ?? courseId}_${topicId ?? 'all'}'),
                  initialValue: topicId,
                  isExpanded: true,
                  allowClear: true,
                  decoration: const InputDecoration(
                      labelText: 'Target Lesson (Optional)',
                      border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Module Level')),
                    ...lessons
                        .where((l) =>
                            l['course_id']?.toString() == courseId &&
                            (chapterId == null ||
                                l['chapter_id']?.toString() == chapterId))
                        .map((l) => DropdownMenuItem(
                            value: l['id'].toString(),
                            child: Text(l['title'].toString(),
                                overflow: TextOverflow.ellipsis))),
                  ],
                  onChanged: (v) => setSt(() => topicId = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Link Resources'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _api.runContentLibraryV2Op('bulk_action', payload: {
        'bulk_op': 'link_course',
        'resource_ids': resourceIds,
        'course_id': courseId,
        'chapter_id': chapterId,
        'topic_id': topicId,
      });
      setState(() => _selectedIds.clear());
      _load();
    }
  }

  Future<void> _handleBulkOp(String op) async {
    if (_selectedIds.isEmpty) return;
    final ids = _selectedIds.toList();
    if (op == 'link_course') {
      await _openLinkToLessonsDialog(ids);
      return;
    }
    if (op == 'categorize') {
      final p = LmsPalette.of(context);
      final cats = (widget.filters['resource_categories'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (cats.isEmpty) return;
      String chosen = cats.first['code'].toString();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: p.surface,
          title: const Text('Bulk Categorize'),
          content: AppSearchableDropdownFormField<String>.fromMenuItems(
            initialValue: chosen,
            items: cats
                .map((e) => DropdownMenuItem(
                    value: e['code'].toString(),
                    child: Text(e['label'].toString())))
                .toList(),
            onChanged: (v) => chosen = v ?? chosen,
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Apply')),
          ],
        ),
      );
      if (ok != true) return;
      await _api.runContentLibraryV2Op('bulk_action', payload: {
        'bulk_op': 'categorize',
        'resource_ids': ids,
        'category_code': chosen
      });
    } else if (op == 'tag') {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Bulk Add Tags'),
          content: TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                  labelText: 'Tags (comma-separated)',
                  border: OutlineInputBorder())),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Apply')),
          ],
        ),
      );
      if (ok != true || ctrl.text.trim().isEmpty) return;
      await _api.runContentLibraryV2Op('bulk_action', payload: {
        'bulk_op': 'tag',
        'resource_ids': ids,
        'tags': ctrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
      });
    } else {
      await _api.runContentLibraryV2Op('bulk_action',
          payload: {'bulk_op': op, 'resource_ids': ids});
    }
    setState(() => _selectedIds.clear());
    _load();
  }

  Future<void> _deleteResource(Map<String, dynamic> item) async {
    final p = LmsPalette.of(context);
    try {
      await _api.runContentLibraryV2Op('delete',
          payload: {'resource_id': item['id']});
      _load();
    } catch (e) {
      if (!mounted) return;
      final force = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('Resource Currently In Use',
              style: TextStyle(color: p.danger, fontWeight: FontWeight.w800)),
          content: Text(
              '${e.toString().replaceFirst('Exception: ', '')}\n\nDo you want to unlink it from all courses and permanently delete it?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.danger, foregroundColor: Colors.white),
              child: const Text('Unlink & Delete'),
            ),
          ],
        ),
      );
      if (force == true) {
        await _api.runContentLibraryV2Op('delete',
            payload: {'resource_id': item['id'], 'force_unlink': true});
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final totalPages = (_total / _pageSize).ceil().clamp(1, 9999);

    final tabs = [
      ('all', 'All Resources (${_kpis['total_resources'] ?? 0})'),
      ('video', 'Videos (${_kpis['videos'] ?? 0})'),
      ('document', 'Documents (${_kpis['documents'] ?? 0})'),
      ('image', 'Images (${_kpis['images'] ?? 0})'),
      ('audio', 'Audio (${_kpis['audio'] ?? 0})'),
      ('presentation', 'Presentations (${_kpis['presentations'] ?? 0})'),
      ('interactive', 'Interactive (${_kpis['interactive'] ?? 0})'),
      ('scorm_xapi', 'SCORM / xAPI (${_kpis['scorm_xapi'] ?? 0})'),
      ('my_uploads', 'My Uploads (${_kpis['my_uploads'] ?? 0})'),
      ('shared', 'Shared (${_kpis['shared_resources'] ?? 0})'),
      ('archived', 'Archived (${_kpis['archived_resources'] ?? 0})'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Header Bar
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border)),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: p.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.folder_copy_outlined,
                        color: p.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Content Library',
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 17)),
                        Text(
                          'Manage and reuse educational videos, documents, slides, audio, images and interactive assets across courses.',
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                      onPressed: () => _openUploadDialog(bulk: false),
                      icon: const Icon(Icons.upload_rounded, size: 17),
                      label: const Text('Upload')),
                  OutlinedButton.icon(
                      onPressed: () => _openUploadDialog(bulk: true),
                      icon: const Icon(Icons.drive_folder_upload_rounded,
                          size: 17),
                      label: const Text('Bulk Upload')),
                  LmsExportDropdownButton(
                    label: 'Export Metadata',
                    onExportCsv: () => _api.exportContentLibraryMetadata('csv',
                        payload: _buildFilterPayload()),
                    onExportXlsx: () => _api.exportContentLibraryMetadata(
                        'xlsx',
                        payload: _buildFilterPayload()),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'file') _openUploadDialog(bulk: false);
                      if (v == 'bulk') _openUploadDialog(bulk: true);
                      if (v == 'url') _openExternalUrlResourceDialog();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'file',
                          child: ListTile(
                              dense: true,
                              leading:
                                  Icon(Icons.upload_file_rounded, size: 18),
                              title: Text('Upload Single Resource'))),
                      PopupMenuItem(
                          value: 'bulk',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.collections_bookmark_outlined,
                                  size: 18),
                              title: Text('Bulk Upload Multiple Files'))),
                      PopupMenuItem(
                          value: 'url',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.link_rounded, size: 18),
                              title:
                                  Text('Add External URL / Interactive Link'))),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                          gradient: p.primaryGradient,
                          borderRadius: BorderRadius.circular(10)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_rounded,
                              color: Colors.white, size: 18),
                          SizedBox(width: 5),
                          Text('Add Resource',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5)),
                          SizedBox(width: 3),
                          Icon(Icons.arrow_drop_down_rounded,
                              color: Colors.white, size: 18),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. KPI Strip
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(
                icon: Icons.folder_outlined,
                value: '${_kpis['total_resources'] ?? 0}',
                label: 'Total Resources',
                sublabel: '+${_kpis['recently_added_7d'] ?? 0} this week',
                color: p.primary,
                onTap: () => setState(() {
                      _tab = 'all';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.play_circle_outline,
                value: '${_kpis['videos'] ?? 0}',
                label: 'Videos',
                color: p.success,
                onTap: () => setState(() {
                      _tab = 'video';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.description_outlined,
                value: '${_kpis['documents'] ?? 0}',
                label: 'PDFs & Docs',
                color: p.purple,
                onTap: () => setState(() {
                      _tab = 'document';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.image_outlined,
                value: '${_kpis['images'] ?? 0}',
                label: 'Images',
                color: p.teal,
                onTap: () => setState(() {
                      _tab = 'image';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.headphones_outlined,
                value: '${_kpis['audio'] ?? 0}',
                label: 'Audio',
                color: p.warning,
                onTap: () => setState(() {
                      _tab = 'audio';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.slideshow_outlined,
                value: '${_kpis['presentations'] ?? 0}',
                label: 'Presentations',
                color: p.info,
                onTap: () => setState(() {
                      _tab = 'presentation';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.code_rounded,
                value: '${_kpis['interactive'] ?? 0}',
                label: 'Interactive',
                color: p.primary,
                onTap: () => setState(() {
                      _tab = 'interactive';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.sd_storage_outlined,
                value: StudioContentLibraryV2View._fmtBytes(
                    (_kpis['storage_used_bytes'] as num?)?.toInt() ?? 0),
                label: 'Storage Used',
                color: p.teal),
          ],
        ),
        const SizedBox(height: 14),

        // 3. Scrollable Scope Tabs
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: tabs.map((t) {
              final active = _tab == t.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(t.$2),
                  selected: active,
                  selectedColor: p.primary,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                      color: active ? Colors.white : p.text,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5),
                  onSelected: (_) {
                    setState(() {
                      _tab = t.$1;
                      _page = 1;
                    });
                    _load();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),

        // 4. Filter Sidebar + Resource Grid / Table
        LayoutBuilder(
          builder: (ctx, c) {
            final isWide = c.maxWidth >= 960;
            final filterCard = _buildFiltersSidebar(p);
            final mainContent = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Toolbar: Search, Sort, Grid/List, Bulk Bar
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.border)),
                  child: Column(
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (!isWide)
                            OutlinedButton.icon(
                              onPressed: () => showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                builder: (_) => Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: SingleChildScrollView(
                                        child: filterCard)),
                              ),
                              icon: const Icon(Icons.filter_list_rounded,
                                  size: 17),
                              label: const Text('Filters'),
                            ),
                          SizedBox(
                            width: isWide ? 340 : 230,
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (_) {
                                _debounce?.cancel();
                                _debounce = Timer(
                                    const Duration(milliseconds: 350), () {
                                  _page = 1;
                                  _load();
                                });
                              },
                              decoration: InputDecoration(
                                hintText:
                                    'Search resources by title, tags or description...',
                                isDense: true,
                                prefixIcon:
                                    const Icon(Icons.search_rounded, size: 18),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 195,
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              key: ValueKey('cl_sort_$_sort'),
                              initialValue: _sort,
                              isDense: true,
                              decoration: InputDecoration(
                                  labelText: 'Sort by',
                                  isDense: true,
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10))),
                              items: const [
                                DropdownMenuItem(
                                    value: 'recently_added',
                                    child: Text('Recently Added')),
                                DropdownMenuItem(
                                    value: 'most_used',
                                    child: Text('Most Used')),
                                DropdownMenuItem(
                                    value: 'largest_size',
                                    child: Text('Largest File Size')),
                                DropdownMenuItem(
                                    value: 'title_asc',
                                    child: Text('Title A–Z')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() {
                                    _sort = v;
                                    _page = 1;
                                  });
                                  _load();
                                }
                              },
                            ),
                          ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                  value: true,
                                  icon:
                                      Icon(Icons.grid_view_rounded, size: 17)),
                              ButtonSegment(
                                  value: false,
                                  icon:
                                      Icon(Icons.view_list_rounded, size: 17)),
                            ],
                            selected: {_gridMode},
                            onSelectionChanged: (v) =>
                                setState(() => _gridMode = v.first),
                          ),
                        ],
                      ),
                      if (_selectedIds.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                              color: p.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10)),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('${_selectedIds.length} selected',
                                  style: TextStyle(
                                      color: p.primary,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5)),
                              OutlinedButton.icon(
                                  onPressed: () => _handleBulkOp('categorize'),
                                  icon: const Icon(Icons.category_outlined,
                                      size: 15),
                                  label: const Text('Categorize')),
                              OutlinedButton.icon(
                                  onPressed: () => _handleBulkOp('tag'),
                                  icon:
                                      const Icon(Icons.label_outline, size: 15),
                                  label: const Text('Tag')),
                              OutlinedButton.icon(
                                  onPressed: () => _handleBulkOp('link_course'),
                                  icon: const Icon(Icons.add_link_rounded,
                                      size: 15),
                                  label: const Text('Link Lessons')),
                              OutlinedButton.icon(
                                onPressed: () => _handleBulkOp(
                                    _tab == 'archived' ? 'restore' : 'archive'),
                                icon: Icon(
                                    _tab == 'archived'
                                        ? Icons.restore_rounded
                                        : Icons.archive_outlined,
                                    size: 15),
                                label: Text(
                                    _tab == 'archived' ? 'Restore' : 'Archive'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                if (_loading && _items.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: LinearProgressIndicator(minHeight: 2.5),
                  ),
                if (_error != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                        color: p.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.danger)),
                    child: Text(_error!,
                        style: TextStyle(
                            color: p.danger, fontWeight: FontWeight.w700)),
                  )
                else if (_loading && _items.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(36),
                    decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: p.border)),
                    child: Column(
                      children: [
                        Icon(Icons.folder_open_rounded,
                            size: 48, color: p.textMuted),
                        const SizedBox(height: 10),
                        Text('No learning resources match the active filters.',
                            style: TextStyle(
                                color: p.text, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        TextButton.icon(
                            onPressed: _resetFilters,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Reset All Filters')),
                      ],
                    ),
                  )
                else if (_gridMode)
                  _buildGridView(p)
                else
                  _buildTableView(p),

                const SizedBox(height: 12),
                LmsServerPaginationBar(
                  page: _page,
                  totalPages: totalPages,
                  totalCount: _total,
                  visibleCount: _items.length,
                  pageSize: _pageSize,
                  itemLabel: 'resources',
                  onPageChanged: (pg) {
                    setState(() => _page = pg);
                    _load();
                  },
                ),
              ],
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 265, child: filterCard),
                  const SizedBox(width: 14),
                  Expanded(child: mainContent),
                ],
              );
            }
            return mainContent;
          },
        ),
      ],
    );
  }

  Widget _buildFiltersSidebar(LmsPalette p) {
    final sessions = (widget.filters['academic_sessions'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .where(
            (m) => _courseId == null || m['course_id']?.toString() == _courseId)
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final lessons = (widget.filters['lessons'] as List? ?? [])
        .where((l) =>
            (_courseId == null || l['course_id']?.toString() == _courseId) &&
            (_chapterId == null || l['chapter_id']?.toString() == _chapterId))
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final rTypes = (widget.filters['resource_types'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final rCats = (widget.filters['resource_categories'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final statuses = (widget.filters['publication_statuses'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final revStatuses = (widget.filters['review_statuses'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final instructors = (widget.filters['instructors'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();

    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.border)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                    child: Text('Filters',
                        style: TextStyle(
                            color: p.text,
                            fontWeight: FontWeight.w800,
                            fontSize: 15),
                        overflow: TextOverflow.ellipsis)),
                TextButton(
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  onPressed: _resetFilters,
                  child: const Text('Reset All'),
                ),
              ],
            ),
            const Divider(height: 14),
            LmsSearchableFilterDropdown(
              label: 'Academic Session',
              value: _academicSession,
              items: sessions,
              onChanged: (v) {
                setState(() {
                  _academicSession = v;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Course',
              value: _courseId,
              items: courses,
              onChanged: (v) {
                setState(() {
                  _courseId = v;
                  _chapterId = null;
                  _topicId = null;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Subject',
              value: _subjectId,
              items: subjects,
              onChanged: (v) {
                setState(() {
                  _subjectId = v;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Module',
              value: _chapterId,
              items: modules,
              onChanged: (v) {
                setState(() {
                  _chapterId = v;
                  _topicId = null;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Lesson',
              value: _topicId,
              items: lessons,
              onChanged: (v) {
                setState(() {
                  _topicId = v;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Category',
              value: _categoryCode,
              items: rCats,
              onChanged: (v) {
                setState(() {
                  _categoryCode = v;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Review Status',
              value: _reviewStatus,
              items: revStatuses,
              onChanged: (v) {
                setState(() {
                  _reviewStatus = v;
                  _page = 1;
                });
                _load();
              },
            ),
            LmsSearchableFilterDropdown(
              label: 'Uploaded By',
              value: _uploadedBy,
              items: instructors,
              onChanged: (v) {
                setState(() {
                  _uploadedBy = v;
                  _page = 1;
                });
                _load();
              },
            ),
            TextField(
              decoration: InputDecoration(
                  labelText: 'Tags',
                  hintText: 'Filter by tag...',
                  isDense: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10))),
              onSubmitted: (v) {
                setState(() {
                  _tagQuery = v;
                  _page = 1;
                });
                _load();
              },
            ),
            const SizedBox(height: 12),
            Text('Content Type',
                style: TextStyle(
                    color: p.text,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5)),
            const SizedBox(height: 4),
            ...rTypes.map((rt) {
              final code = rt['code'].toString();
              return CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(rt['label'].toString(),
                    style: TextStyle(color: p.text, fontSize: 12.5)),
                value: _selectedTypes.contains(code),
                onChanged: (chk) {
                  setState(() {
                    if (chk == true) {
                      _selectedTypes.add(code);
                    } else {
                      _selectedTypes.remove(code);
                    }
                    _page = 1;
                  });
                  _load();
                },
              );
            }),
            const SizedBox(height: 8),
            Text('Status',
                style: TextStyle(
                    color: p.text,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5)),
            const SizedBox(height: 4),
            ...statuses.take(5).map((st) {
              final code = st['code'].toString();
              return CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(st['label'].toString(),
                    style: TextStyle(color: p.text, fontSize: 12.5)),
                value: _selectedStatuses.contains(code),
                onChanged: (chk) {
                  setState(() {
                    if (chk == true) {
                      _selectedStatuses.add(code);
                    } else {
                      _selectedStatuses.remove(code);
                    }
                    _page = 1;
                  });
                  _load();
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildGridView(LmsPalette p) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: 204,
          ),
          itemBuilder: (_, i) {
            final it = _items[i];
            final rType =
                (it['resource_type']?.toString() ?? 'document').toLowerCase();
            final pub = (it['publication_status']?.toString() ?? 'published')
                .toLowerCase();
            final checked = _selectedIds.contains(it['id'].toString());
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: checked ? p.primary : p.border,
                    width: checked ? 1.5 : 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Checkbox(
                        value: checked,
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _selectedIds.add(it['id'].toString());
                          } else {
                            _selectedIds.remove(it['id'].toString());
                          }
                        }),
                      ),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                            color: p.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10)),
                        child: Icon(
                            StudioContentLibraryV2View._iconForType(rType),
                            color: p.primary,
                            size: 20),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(it['title']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: p.text,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5)),
                            Text(
                                '${it['subject_name']} • v${it['version_number'] ?? 1}',
                                style: TextStyle(
                                    color: p.textMuted, fontSize: 11)),
                          ],
                        ),
                      ),
                      LmsStatusBadge(
                          pub.toUpperCase(),
                          pub == 'published'
                              ? p.success
                              : (pub == 'archived' ? p.textMuted : p.warning)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    (it['description']?.toString() ?? '').isEmpty
                        ? (it['file_name']?.toString() ??
                            'Central repository resource')
                        : it['description'].toString(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textMuted, fontSize: 12),
                  ),
                  const Spacer(),
                  Text(
                    '${rType.toUpperCase()} • ${StudioContentLibraryV2View._fmtBytes((it['file_size_bytes'] as num?)?.toInt() ?? 0)} • ${it['linked_courses_count'] ?? 0} Courses • ${it['usage_count'] ?? 0} Lessons',
                    style: TextStyle(
                        color: p.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: _buildRowActionButtons(p, it),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTableView(LmsPalette p) {
    final allChecked = _items.isNotEmpty &&
        _items.every((e) => _selectedIds.contains(e['id'].toString()));
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Builder(builder: (context) {
          const colKeys = [null, 'title', 'resource_type', 'file_size_bytes', null, 'usage_count', 'publication_status', 'created_at', null];
          final sIdx = _sortBy != null ? colKeys.indexOf(_sortBy) : -1;
          void toggleSort(String key) {
            setState(() {
              _sortAsc = _sortBy == key ? !_sortAsc : true;
              _sortBy = key;
              _page = 1;
            });
            _load();
          }
          return ResizableDataTable(
          sortColumnIndex: sIdx >= 0 ? sIdx : null,
          sortAscending: _sortAsc,
          showCheckboxColumn: false,
          headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
          columns: [
            DataColumn(
              label: Checkbox(
                tristate: true,
                value: allChecked
                    ? true
                    : (_items.any((e) => _selectedIds.contains(e['id'].toString()))
                        ? null
                        : false),
                onChanged: (_) => setState(() {
                  if (allChecked) {
                    _selectedIds
                        .removeAll(_items.map((e) => e['id'].toString()));
                  } else {
                    _selectedIds.addAll(_items.map((e) => e['id'].toString()));
                  }
                }),
              ),
            ),
            DataColumn(
                onSort: (_, __) => toggleSort('title'),
                label: const Text('Resource',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('resource_type'),
                label: const Text('Type',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                numeric: true,
                onSort: (_, __) => toggleSort('file_size_bytes'),
                label: const Text('Size',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            const DataColumn(
                label: Text('Linked To',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                numeric: true,
                onSort: (_, __) => toggleSort('usage_count'),
                label: const Text('Usage',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('publication_status'),
                label: const Text('Status',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('created_at'),
                label: const Text('Created On',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            const DataColumn(
                label: Text('Actions',
                    style: TextStyle(fontWeight: FontWeight.w800))),
          ],
          rows: _items.map((it) {
            final id = it['id'].toString();
            final rType =
                (it['resource_type']?.toString() ?? 'document').toLowerCase();
            final pub = (it['publication_status']?.toString() ?? 'published')
                .toLowerCase();
            final tags = ((it['tags'] as List?) ?? []).join(', ');
            return DataRow(
              selected: _selectedIds.contains(id),
              cells: [
                DataCell(Checkbox(
                  value: _selectedIds.contains(id),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selectedIds.add(id);
                    } else {
                      _selectedIds.remove(id);
                    }
                  }),
                )),
                DataCell(SizedBox(
                  width: 240,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                            color: p.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8)),
                        child: Icon(
                            StudioContentLibraryV2View._iconForType(rType),
                            color: p.primary,
                            size: 18),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(it['title']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: p.text,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13)),
                            Text(
                              tags.isNotEmpty
                                  ? tags
                                  : (it['subject_name']?.toString() ??
                                      'General'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(color: p.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )),
                DataCell(LmsStatusBadge(rType.toUpperCase(), p.info)),
                DataCell(Text(
                    StudioContentLibraryV2View._fmtBytes(
                        (it['file_size_bytes'] as num?)?.toInt() ?? 0),
                    style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5))),
                DataCell(Text(
                    '${it['linked_courses_count'] ?? 0} Courses\n${it['linked_lessons_count'] ?? 0} Lessons',
                    style: TextStyle(color: p.textMuted, fontSize: 11.5))),
                DataCell(Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.visibility_outlined,
                        size: 15, color: p.textMuted),
                    const SizedBox(width: 4),
                    Text('${it['views_count'] ?? it['usage_count'] ?? 0}',
                        style: TextStyle(
                            color: p.text,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5)),
                  ],
                )),
                DataCell(LmsStatusBadge(
                    pub == 'published' ? 'Published' : pub.toUpperCase(),
                    pub == 'published'
                        ? p.success
                        : (pub == 'archived' ? p.textMuted : p.warning))),
                DataCell(Text(
                    '${DateFormatter.formatDate(it['created_at'], fallback: '')}\nby ${it['uploader_name'] ?? 'Faculty'}',
                    style: TextStyle(color: p.textMuted, fontSize: 11))),
                DataCell(Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _buildRowActionButtons(p, it))),
              ],
            );
          }).toList(),
        );
        }),
      ),
    );
  }

  List<Widget> _buildRowActionButtons(LmsPalette p, Map<String, dynamic> it) {
    final isArchived =
        it['is_archived'] == true || it['publication_status'] == 'archived';
    return [
      IconButton(
          tooltip: 'Preview',
          icon: const Icon(Icons.visibility_outlined, size: 18),
          onPressed: () => _previewResource(it)),
      IconButton(
          tooltip: 'Edit Metadata',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: () => _openEditMetadata(it)),
      IconButton(
        tooltip: 'Duplicate Metadata',
        icon: const Icon(Icons.copy_rounded, size: 17),
        onPressed: () async {
          await _api.runContentLibraryV2Op('duplicate_metadata',
              payload: {'resource_id': it['id']});
          _load();
        },
      ),
      PopupMenuButton<String>(
        icon: const Icon(Icons.more_horiz_rounded, size: 18),
        onSelected: (v) async {
          if (v == 'usage') {
            _showUsageDialog(it);
          } else if (v == 'versions') {
            _showVersionHistoryDialog(it);
          } else if (v == 'link') {
            _openLinkToLessonsDialog([it['id'].toString()]);
          } else if (v == 'copy_ref') {
            await Clipboard.setData(ClipboardData(
                text: LmsPalette.resolveUrl(it['file_url']?.toString())));
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Resource reference copied!')));
            }
          } else if (v == 'download') {
            final url = LmsPalette.resolveUrl(it['file_url']?.toString());
            if (url.isNotEmpty) {
              _api.downloadResourceFile(
                  url, it['file_name']?.toString() ?? 'resource');
            }
          } else if (v == 'archive') {
            await _api.runContentLibraryV2Op(isArchived ? 'restore' : 'archive',
                payload: {'resource_id': it['id']});
            _load();
          } else if (v == 'delete') {
            _deleteResource(it);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(
              value: 'usage',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.account_tree_outlined, size: 18),
                  title: Text('View Usage'))),
          const PopupMenuItem(
              value: 'versions',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.history_rounded, size: 18),
                  title: Text('Version History & Replace File'))),
          const PopupMenuItem(
              value: 'link',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.add_link_rounded, size: 18),
                  title: Text('Link to Courses / Lessons'))),
          const PopupMenuItem(
              value: 'copy_ref',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.link_rounded, size: 18),
                  title: Text('Copy Resource Reference'))),
          if (it['is_downloadable'] == true)
            const PopupMenuItem(
                value: 'download',
                child: ListTile(
                    dense: true,
                    leading: Icon(Icons.download_rounded, size: 18),
                    title: Text('Download'))),
          PopupMenuItem(
              value: 'archive',
              child: ListTile(
                  dense: true,
                  leading: Icon(
                      isArchived
                          ? Icons.restore_rounded
                          : Icons.archive_outlined,
                      size: 18),
                  title: Text(isArchived ? 'Restore' : 'Archive'))),
          PopupMenuItem(
              value: 'delete',
              child: ListTile(
                  dense: true,
                  leading:
                      Icon(Icons.delete_outline, color: p.danger, size: 18),
                  title: Text('Delete', style: TextStyle(color: p.danger)))),
        ],
      ),
    ];
  }
}

class _UploadQueueEntry {
  final PlatformFile file;
  double progress;
  String
      status; // 'pending' | 'uploading' | 'done' | 'failed' | 'cancelled' | 'duplicate'
  String? error;
  String? existingResourceId;
  _UploadQueueEntry(this.file)
      : progress = 0,
        status = 'pending';
}

class _ContentLibraryUploadDialog extends StatefulWidget {
  final Map<String, dynamic> filters;
  final bool initialMulti;
  final LmsApiService api;
  const _ContentLibraryUploadDialog(
      {required this.filters, required this.initialMulti, required this.api});

  @override
  State<_ContentLibraryUploadDialog> createState() =>
      _ContentLibraryUploadDialogState();
}

class _ContentLibraryUploadDialogState
    extends State<_ContentLibraryUploadDialog> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  final List<_UploadQueueEntry> _queue = [];
  String? _categoryCode;
  String? _subjectId;
  String? _courseId;
  String? _chapterId;
  String? _topicId;
  String _visibility = 'shared';
  bool _uploading = false;
  bool _anySaved = false;

  Future<void> _pickFiles() async {
    final res = await FilePicker.platform
        .pickFiles(allowMultiple: true, withData: true);
    if (res == null) return;
    setState(() {
      for (final f in res.files) {
        if (f.bytes == null) continue;
        _queue.add(_UploadQueueEntry(f));
      }
      if (_queue.length == 1 && _titleCtrl.text.trim().isEmpty) {
        _titleCtrl.text = _queue.first.file.name;
      }
    });
  }

  Future<void> _uploadEntry(_UploadQueueEntry entry,
      {bool allowDup = false}) async {
    if (entry.status == 'cancelled') return;
    setState(() {
      entry.status = 'uploading';
      entry.progress = 0.25;
      entry.error = null;
    });
    try {
      final bytes = entry.file.bytes!;
      final ext = entry.file.name.split('.').last.toLowerCase();
      if (['exe', 'bat', 'cmd', 'sh', 'ps1'].contains(ext)) {
        throw Exception('Security policy blocks .$ext executable files.');
      }
      if (bytes.length > 524288000) {
        throw Exception('File exceeds 500 MB upload limit.');
      }
      setState(() => entry.progress = 0.55);

      final res = await widget.api.uploadContentLibraryResource(
        bytes,
        entry.file.name,
        fields: {
          'title': _queue.length == 1 && _titleCtrl.text.trim().isNotEmpty
              ? _titleCtrl.text.trim()
              : entry.file.name,
          'description': _descCtrl.text.trim(),
          if (_categoryCode != null) 'category_code': _categoryCode!,
          if (_subjectId != null) 'subject_id': _subjectId!,
          if (_courseId != null) 'course_id': _courseId!,
          if (_chapterId != null) 'chapter_id': _chapterId!,
          if (_topicId != null) 'topic_id': _topicId!,
          'tags': _tagsCtrl.text.trim(),
          'visibility': _visibility,
          'allow_duplicate': allowDup.toString(),
        },
      );
      if (!mounted) return;
      if (res['duplicate_detected'] == true) {
        setState(() {
          entry.status = 'duplicate';
          entry.existingResourceId = res['existing_resource_id']?.toString();
          entry.error = 'Identical file already exists in Content Library.';
        });
      } else {
        setState(() {
          entry.status = 'done';
          entry.progress = 1.0;
          _anySaved = true;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        entry.status = 'failed';
        entry.error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _startAll() async {
    setState(() => _uploading = true);
    for (final q
        in _queue.where((e) => e.status == 'pending' || e.status == 'failed')) {
      await _uploadEntry(q);
    }
    if (!mounted) return;
    setState(() => _uploading = false);
    if (_queue.isNotEmpty &&
        _queue.every((e) => e.status == 'done' || e.status == 'cancelled')) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .where(
            (m) => _courseId == null || m['course_id']?.toString() == _courseId)
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final lessons = (widget.filters['lessons'] as List? ?? [])
        .where((l) =>
            (_courseId == null || l['course_id']?.toString() == _courseId) &&
            (_chapterId == null || l['chapter_id']?.toString() == _chapterId))
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final cats = (widget.filters['resource_categories'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final vis = (widget.filters['visibilities'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: p.surface,
      title: Text(
          widget.initialMulti
              ? 'Bulk Upload Resources'
              : 'Upload Resource to Content Library',
          style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: math.min(660.0, MediaQuery.sizeOf(context).width - 80),
        height: math.min(500.0, MediaQuery.sizeOf(context).height * 0.7),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: _uploading ? null : _pickFiles,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: p.primary.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: p.primary.withValues(alpha: 0.45)),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.cloud_upload_outlined,
                          size: 36, color: p.primary),
                      const SizedBox(height: 6),
                      Text(
                          'Click to choose single or multiple files (Video, PDF, Presentation, Image, Audio, SCORM/ZIP)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      Text('Max 500 MB • Duplicate SHA-256 check enabled',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    ],
                  ),
                ),
              ),
              if (_queue.isNotEmpty) ...[
                const SizedBox(height: 10),
                ..._queue.map((e) => Card(
                      color: p.surfaceAlt,
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        title: Text(e.file.name,
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5)),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                '${StudioContentLibraryV2View._fmtBytes(e.file.bytes?.length ?? 0)} • ${e.status.toUpperCase()}${e.error != null ? ' — ${e.error}' : ''}',
                                style: TextStyle(
                                    color: e.status == 'failed' ||
                                            e.status == 'duplicate'
                                        ? p.danger
                                        : p.textMuted,
                                    fontSize: 11)),
                            if (e.status == 'uploading')
                              LinearProgressIndicator(value: e.progress),
                          ],
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            if (e.status == 'duplicate')
                              TextButton(
                                  onPressed: () =>
                                      _uploadEntry(e, allowDup: true),
                                  child: const Text('Upload Copy')),
                            if (e.status == 'failed')
                              TextButton(
                                  onPressed: () => _uploadEntry(e),
                                  child: const Text('Retry')),
                            if (e.status == 'pending' ||
                                e.status == 'uploading')
                              IconButton(
                                  icon: const Icon(Icons.cancel_outlined,
                                      size: 18),
                                  onPressed: () =>
                                      setState(() => e.status = 'cancelled')),
                          ],
                        ),
                      ),
                    )),
              ],
              const SizedBox(height: 12),
              TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Resource Title (Single Upload)',
                      border: OutlineInputBorder(),
                      isDense: true)),
              const SizedBox(height: 8),
              TextField(
                  controller: _descCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                      labelText: 'Description',
                      border: OutlineInputBorder(),
                      isDense: true)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Subject',
                          value: _subjectId,
                          items: subjects,
                          onChanged: (v) => setState(() => _subjectId = v))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Category',
                          value: _categoryCode,
                          items: cats,
                          onChanged: (v) => setState(() => _categoryCode = v))),
                ],
              ),
              Row(
                children: [
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Course',
                          value: _courseId,
                          items: courses,
                          onChanged: (v) => setState(() {
                                _courseId = v;
                                _chapterId = null;
                                _topicId = null;
                              }))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Module',
                          value: _chapterId,
                          items: modules,
                          onChanged: (v) => setState(() {
                                _chapterId = v;
                                _topicId = null;
                              }))),
                ],
              ),
              Row(
                children: [
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Lesson',
                          value: _topicId,
                          items: lessons,
                          onChanged: (v) => setState(() => _topicId = v))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: LmsSearchableFilterDropdown(
                          label: 'Visibility',
                          value: _visibility,
                          items: vis,
                          onChanged: (v) =>
                              setState(() => _visibility = v ?? 'shared'))),
                ],
              ),
              TextField(
                  controller: _tagsCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Tags (comma-separated)',
                      border: OutlineInputBorder(),
                      isDense: true)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed:
                _uploading ? null : () => Navigator.pop(context, _anySaved),
            child: Text(_anySaved ? 'Done' : 'Close')),
        ElevatedButton.icon(
          onPressed: (_uploading || _queue.isEmpty) ? null : _startAll,
          style: ElevatedButton.styleFrom(
              backgroundColor: p.primary, foregroundColor: Colors.white),
          icon: const Icon(Icons.cloud_done_rounded, size: 17),
          label: Text(
              _uploading ? 'Uploading...' : 'Start Upload (${_queue.length})'),
        ),
      ],
    );
  }
}
