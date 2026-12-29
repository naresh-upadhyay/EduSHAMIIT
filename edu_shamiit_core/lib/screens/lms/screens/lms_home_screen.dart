import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_class_section_tab.dart';
import '../widgets/lms_general_tab.dart';
import '../widgets/lms_palette.dart';
import '../widgets/lms_subject_tab.dart';

/// Complete Enterprise LMS Discovery Screen uniting General, Subject,
/// Class-Section modes, Global Search, Notifications, XP Summary Panel, and Teacher Studio jump.
class LmsHomeScreen extends ConsumerStatefulWidget {
  final String initialMode;
  final String? courseRoutePrefix;
  final String? studioRoute;
  final String? xpRoute;
  final bool isStaffOverride;

  const LmsHomeScreen({
    super.key,
    this.initialMode = 'general',
    this.courseRoutePrefix,
    this.studioRoute,
    this.xpRoute,
    this.isStaffOverride = false,
  });

  @override
  ConsumerState<LmsHomeScreen> createState() => _LmsHomeScreenState();
}

class _LmsHomeScreenState extends ConsumerState<LmsHomeScreen> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loadingInitial = true;
  bool _loadingCatalog = false;
  String? _error;

  Map<String, dynamic> _context = {};
  Map<String, dynamic> _filters = {};
  Map<String, dynamic> _catalog = {};

  late String _mode;
  String _contentTab = 'all';
  String _classNav = 'my_class';
  String? _category;
  String? _contentType;
  String? _difficulty;
  String? _language;
  String? _subjectId;
  String? _classId;
  String? _sectionId;
  bool _myLearningOnly = false;
  String _search = '';
  String _sort = 'recently_added';
  int _page = 1;
  bool _isListMode = false;

  int _unreadNotifs = 0;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _loadInitial();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loadingInitial = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _api.getContext(),
        _api.getFilters(),
        _api.discoverCatalog(mode: _mode, page: 1),
        _api.getNotifications(),
      ]);
      if (!mounted) return;
      final notifs = results[3] as List<Map<String, dynamic>>;
      setState(() {
        _context = results[0] as Map<String, dynamic>;
        _filters = results[1] as Map<String, dynamic>;
        _catalog = results[2] as Map<String, dynamic>;
        _unreadNotifs = notifs.where((n) => n['is_read'] != true).length;
        _classId ??= _context['class_id']?.toString();
        _sectionId ??= _context['section_id']?.toString();
        _loadingInitial = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loadingInitial = false;
      });
    }
  }

  Future<void> _refreshCatalog() async {
    setState(() {
      _loadingCatalog = true;
      _error = null;
    });
    try {
      final res = await _api.discoverCatalog(
        mode: _mode,
        contentTab: _contentTab,
        category: _category,
        contentType: _contentType,
        difficulty: _difficulty,
        language: _language,
        subjectId: _subjectId,
        classId: _mode == 'class_section' ? _classId : null,
        sectionId: _mode == 'class_section' ? _sectionId : null,
        classNav: _classNav,
        myLearningOnly: _myLearningOnly,
        search: _search,
        sort: _sort,
        page: _page,
      );
      if (!mounted) return;
      setState(() {
        _catalog = res;
        _loadingCatalog = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loadingCatalog = false;
      });
    }
  }

  bool get _isStaff {
    if (widget.isStaffOverride) return true;
    final role = (_context['role']?.toString() ?? 'student').toLowerCase();
    return role != 'student' && role != 'parent';
  }

  String _resolveCourseBase() {
    if (widget.courseRoutePrefix != null) return widget.courseRoutePrefix!;
    final path = GoRouterState.of(context).uri.path;
    if (path.startsWith('/admin')) return '/admin/lms/courses';
    if (path.startsWith('/teacher')) return '/teacher/lms/courses';
    return '/student/lms/courses';
  }

  void _openCourse(String courseId, {String? topicId}) {
    final base = _resolveCourseBase();
    final qp = topicId != null && topicId.isNotEmpty ? '?topicId=$topicId' : '';
    context.push('$base/$courseId$qp').then((_) {
      _loadInitial();
    });
  }

  Future<void> _toggleBookmark(Map<String, dynamic> item) async {
    try {
      final itemKind = item['item_kind']?.toString() ?? 'course';
      final itemId = (itemKind == 'resource'
              ? item['resource_id']
              : (item['topic_id'] ?? item['course_id'] ?? item['id']))
          .toString();
      final res = await _api.toggleBookmark(
        itemId: itemId,
        itemType: itemKind == 'course' || itemKind == 'assignment' ? 'lms_course' : 'lms_$itemKind',
        title: item['title']?.toString(),
      );
      final bookmarked = res['bookmarked'] == true;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(bookmarked ? 'Saved to bookmarks' : 'Removed from bookmarks'),
          duration: const Duration(seconds: 2),
        ),
      );
      _refreshCatalog();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _downloadItem(Map<String, dynamic> item) async {
    final raw = item['file_url']?.toString() ?? '';
    if (raw.isEmpty) return;
    final url = LmsPalette.resolveUrl(raw);
    final name = item['file_name']?.toString() ?? '${item['title']}.pdf';
    await _api.downloadResourceFile(url, name);
  }

  Future<void> _showNotificationsSheet() async {
    final p = LmsPalette.of(context);
    final notifs = await _api.getNotifications();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notifications_active_rounded, color: p.primary),
                const SizedBox(width: 8),
                Text('LMS & Academic Notifications', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
                const Spacer(),
                IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
              ],
            ),
            const Divider(),
            Expanded(
              child: notifs.isEmpty
                  ? Center(child: Text('All caught up! No notifications yet.', style: TextStyle(color: p.textMuted)))
                  : ListView.separated(
                      itemCount: notifs.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (c, i) {
                        final n = notifs[i];
                        final read = n['is_read'] == true;
                        return ListTile(
                          leading: Icon(read ? Icons.mark_email_read_outlined : Icons.circle_notifications_rounded, color: read ? p.textMuted : p.primary),
                          title: Text(n['title']?.toString() ?? 'Notification', style: TextStyle(color: p.text, fontWeight: read ? FontWeight.w500 : FontWeight.w700, fontSize: 13.5)),
                          subtitle: Text((n['message'] ?? n['body'] ?? '').toString(), maxLines: 2, style: TextStyle(color: p.textMuted, fontSize: 12)),
                          onTap: () async {
                            if (n['id'] != null) await _api.markNotificationRead(n['id'].toString());
                            if (ctx.mounted) Navigator.pop(ctx);
                            final refType = (n['reference_type'] ?? '').toString().toLowerCase();
                            final refId = (n['reference_id'] ?? '').toString();
                            if (refId.isNotEmpty && (refType == 'lms_course' || refType == 'lms_qa') && mounted) {
                              context.go('${widget.courseRoutePrefix}/$refId');
                              return;
                            }
                            _loadInitial();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final perm = ref.watch(permissionProvider);
    final enforceLmsRbac = perm.isLoaded && widget.isStaffOverride;
    final canOpenStudio = !enforceLmsRbac || perm.canViewScreen('lms.screen.studio.view');
    final visibleModes = <String>[
      if (!enforceLmsRbac || perm.canViewTab('lms.screen.home.tab.general.view')) 'general',
      if (!enforceLmsRbac || perm.canViewTab('lms.screen.home.tab.subject.view')) 'subject',
      if (!enforceLmsRbac || perm.canViewTab('lms.screen.home.tab.class_section.view')) 'class_section',
    ];
    if (visibleModes.isNotEmpty && !visibleModes.contains(_mode)) {
      final fallback = visibleModes.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _mode == fallback) return;
        setState(() {
          _mode = fallback;
          _contentTab = 'all';
          _page = 1;
        });
        _refreshCatalog();
      });
    }

    if (_loadingInitial) {
      return Scaffold(
        backgroundColor: p.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: p.primary),
              const SizedBox(height: 12),
              Text('Loading Learning Management System...', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }

    final categories = (_filters['categories'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final lessonTypes = (_filters['lesson_types'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final levels = (_filters['levels'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final languages = (_filters['languages'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final classes = (_filters['classes'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final sections = (_filters['sections'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    final xp = Map<String, dynamic>.from(_context['xp'] as Map? ?? {});
    final curXp = (xp['current_xp'] as num?)?.toInt() ?? 0;
    final nextXp = (xp['next_level_xp'] as num?)?.toInt() ?? 1000;
    final lvl = (xp['level_number'] as num?)?.toInt() ?? 1;
    final streak = (xp['learning_streak'] as num?)?.toInt() ?? 0;
    final xpWeek = (xp['xp_this_week'] as num?)?.toInt() ?? 0;
    final hasActiveFilters = (_category != null && _category!.isNotEmpty) ||
        (_contentType != null && _contentType!.isNotEmpty) ||
        (_difficulty != null && _difficulty!.isNotEmpty) ||
        (_language != null && _language!.isNotEmpty) ||
        _myLearningOnly ||
        _search.isNotEmpty;

    return Scaffold(
      backgroundColor: p.bg,
      body: RefreshIndicator(
        onRefresh: _loadInitial,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Top Search & Notifications Bar (Full Width Desktop/Tablet/Mobile)
              LayoutBuilder(
                builder: (ctx, c) {
                  final isCompact = c.maxWidth < 680;
                  final searchField = TextField(
                    controller: _searchCtrl,
                    onChanged: (v) {
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 350), () {
                        _search = v.trim();
                        _page = 1;
                        _refreshCatalog();
                      });
                    },
                    style: TextStyle(color: p.text, fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Search courses, topics, lessons...',
                      hintStyle: TextStyle(color: p.textMuted, fontSize: 13.5),
                      prefixIcon: Icon(Icons.search_rounded, color: p.textMuted, size: 20),
                      suffixIcon: _search.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                _search = '';
                                _page = 1;
                                _refreshCatalog();
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: p.surface,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: p.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: p.border)),
                    ),
                  );

                  final actionsCluster = Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_isStaff && widget.studioRoute != null && canOpenStudio)
                        ElevatedButton.icon(
                          onPressed: () => context.push(widget.studioRoute!).then((_) => _loadInitial()),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: p.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                          ),
                          icon: const Icon(Icons.edit_note_rounded, size: 18),
                          label: const Text('LMS Studio & Assign', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      Stack(
                        children: [
                          IconButton(
                            onPressed: _showNotificationsSheet,
                            style: IconButton.styleFrom(backgroundColor: p.surface, side: BorderSide(color: p.border)),
                            icon: Icon(Icons.notifications_none_rounded, color: p.text),
                            tooltip: 'Notifications',
                          ),
                          if (_unreadNotifs > 0)
                            Positioned(
                              right: 4,
                              top: 4,
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(color: p.danger, shape: BoxShape.circle),
                                child: Text('$_unreadNotifs', style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w800)),
                              ),
                            ),
                        ],
                      ),
                      if (_isStaff || !hasAccessibleLeftDrawer(context))
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_context['full_name']?.toString() ?? 'Learner', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                              Text('${_context['class_name'] ?? 'Grade VIII'} - ${_context['section_name'] ?? 'A'}', style: TextStyle(color: p.textMuted, fontSize: 11)),
                            ],
                          ),
                        ),
                    ],
                  );

                  if (isCompact) {
                    return SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          searchField,
                          const SizedBox(height: 10),
                          Align(alignment: Alignment.centerRight, child: actionsCluster),
                        ],
                      ),
                    );
                  }
                  return SizedBox(
                    width: double.infinity,
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: searchField,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        actionsCluster,
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),

              // 2. LMS Header + XP Summary Panel (Full Width Desktop/Tablet/Mobile)
              LayoutBuilder(
                builder: (ctx, c) {
                  final isCompact = c.maxWidth < 760;
                  final titleBlock = Row(
                    mainAxisSize: isCompact ? MainAxisSize.max : MainAxisSize.min,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(gradient: p.primaryGradient, borderRadius: BorderRadius.circular(14)),
                        child: const Icon(Icons.menu_book_rounded, color: Colors.white, size: 26),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Learning Management System (LMS)',
                              style: TextStyle(color: p.text, fontSize: isCompact ? 18 : 21, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Explore courses, learn at your pace and earn XP for every completion.',
                              style: TextStyle(color: p.textMuted, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );

                  final xpPanel = InkWell(
                    onTap: () {
                      final path = GoRouterState.of(context).uri.path;
                      final dest = widget.xpRoute ??
                          (path.startsWith('/admin')
                              ? '/admin/achievements'
                              : path.startsWith('/teacher')
                                  ? '/teacher/achievements'
                                  : '/student/achievements');
                      context.go(dest);
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: p.purple.withValues(alpha: 0.14), shape: BoxShape.circle),
                            child: Icon(Icons.workspace_premium_rounded, color: p.purple, size: 21),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text('Level $lvl', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
                                  const SizedBox(width: 10),
                                  Text('$curXp / $nextXp XP', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                ],
                              ),
                              const SizedBox(height: 6),
                              SizedBox(
                                width: 155,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: nextXp > 0 ? (curXp / nextXp).clamp(0.0, 1.0) : 0.0,
                                    minHeight: 7,
                                    backgroundColor: p.border,
                                    valueColor: AlwaysStoppedAnimation(p.purple),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text('🔥 $streak day streak • +$xpWeek XP this week', style: TextStyle(color: p.textMuted, fontSize: 10.5)),
                            ],
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(10)),
                            child: Row(
                              children: [
                                Icon(Icons.star_rounded, color: p.xpGold, size: 17),
                                const SizedBox(width: 4),
                                Text('$curXp XP', style: TextStyle(color: p.isDark ? p.xpGold : const Color(0xFFB45309), fontWeight: FontWeight.w800, fontSize: 13.5)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  if (isCompact) {
                    return SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          titleBlock,
                          const SizedBox(height: 12),
                          Align(alignment: Alignment.centerLeft, child: xpPanel),
                        ],
                      ),
                    );
                  }
                  return SizedBox(
                    width: double.infinity,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: titleBlock),
                        const SizedBox(width: 16),
                        xpPanel,
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),

              // 3. Mode Switcher (General, Subject, Class - Section) + Dynamic Lookup Filters Bar
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (visibleModes.contains('general'))
                            _ModePill(
                              icon: Icons.grid_view_rounded,
                              label: 'General',
                              active: _mode == 'general',
                              palette: p,
                              onTap: () {
                                setState(() {
                                  _mode = 'general';
                                  _contentTab = 'all';
                                  _subjectId = null;
                                  _difficulty = null;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (visibleModes.contains('subject'))
                            _ModePill(
                              icon: Icons.menu_book_rounded,
                              label: 'Subject',
                              active: _mode == 'subject',
                              palette: p,
                              onTap: () {
                                setState(() {
                                  _mode = 'subject';
                                  _contentTab = 'all';
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (visibleModes.contains('class_section'))
                            _ModePill(
                              icon: Icons.groups_rounded,
                              label: 'Class - Section',
                              active: _mode == 'class_section',
                              palette: p,
                              onTap: () {
                                setState(() {
                                  _mode = 'class_section';
                                  _contentTab = 'all';
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                        ],
                      ),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _LookupDropdown(
                            palette: p,
                            hint: 'All Categories',
                            value: _category,
                            items: categories,
                            onChanged: (v) {
                              _category = v;
                              _page = 1;
                              _refreshCatalog();
                            },
                          ),
                          _LookupDropdown(
                            palette: p,
                            hint: 'All Types',
                            value: _contentType,
                            items: lessonTypes,
                            onChanged: (v) {
                              _contentType = v;
                              _page = 1;
                              _refreshCatalog();
                            },
                          ),
                          if (languages.isNotEmpty)
                            _LookupDropdown(
                              palette: p,
                              hint: 'Language',
                              value: _language,
                              items: languages,
                              onChanged: (v) {
                                _language = v;
                                _page = 1;
                                _refreshCatalog();
                              },
                            ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('My Learning Only', style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 12.5)),
                              const SizedBox(width: 4),
                              Switch.adaptive(
                                value: _myLearningOnly,
                                activeThumbColor: Colors.white,
                                onChanged: (v) {
                                  _myLearningOnly = v;
                                  _page = 1;
                                  _refreshCatalog();
                                },
                                activeTrackColor: p.primary,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              if (_error != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.danger.withValues(alpha: 0.4))),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline_rounded, color: p.danger),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_error!, style: TextStyle(color: p.text, fontWeight: FontWeight.w600))),
                      TextButton(onPressed: _context.isEmpty ? _loadInitial : _refreshCatalog, child: const Text('Retry')),
                    ],
                  ),
                ),

              if (_loadingCatalog)
                const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator(minHeight: 3)),

              if (_mode == 'general')
                LmsGeneralTab(
                  catalog: _catalog,
                  contextData: _context,
                  levels: levels,
                  activeContentTab: _contentTab,
                  activeSort: _sort,
                  isListMode: _isListMode,
                  hasActiveFilters: hasActiveFilters,
                  onContentTabChanged: (t) {
                    _contentTab = t;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onSortChanged: (s) {
                    _sort = s;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onViewModeChanged: (v) => setState(() => _isListMode = v),
                  onOpenCourse: (id, {topicId}) => _openCourse(id, topicId: topicId),
                  onBookmarkItem: _toggleBookmark,
                  onDownloadItem: _downloadItem,
                  onSelectDifficultyFilter: (lvlCode) {
                    setState(() {
                      _difficulty = lvlCode;
                      _mode = 'subject';
                      _page = 1;
                    });
                    _refreshCatalog();
                  },
                  onClearFilters: () {
                    _searchCtrl.clear();
                    setState(() {
                      _category = null;
                      _contentType = null;
                      _difficulty = null;
                      _language = null;
                      _subjectId = null;
                      _myLearningOnly = false;
                      _search = '';
                      _contentTab = 'all';
                      _page = 1;
                    });
                    _refreshCatalog();
                  },
                  onPageChanged: (pg) {
                    _page = pg;
                    _refreshCatalog();
                  },
                  onUpdateDailyGoal: (goal) async {
                    await _api.updateDailyGoal(goal);
                    _loadInitial();
                  },
                  onRefresh: _refreshCatalog,
                )
              else if (_mode == 'subject')
                LmsSubjectTab(
                  catalog: _catalog,
                  levels: levels,
                  selectedSubjectId: _subjectId,
                  selectedDifficulty: _difficulty,
                  activeContentTab: _contentTab,
                  activeSort: _sort,
                  isListMode: _isListMode,
                  onSubjectChanged: (sid) {
                    _subjectId = sid;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onDifficultyChanged: (d) {
                    _difficulty = d;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onContentTabChanged: (t) {
                    _contentTab = t;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onSortChanged: (s) {
                    _sort = s;
                    _refreshCatalog();
                  },
                  onViewModeChanged: (v) => setState(() => _isListMode = v),
                  onOpenCourse: (id, {topicId}) => _openCourse(id, topicId: topicId),
                  onBookmarkItem: _toggleBookmark,
                  onClearFilters: () {
                    setState(() {
                      _subjectId = null;
                      _difficulty = null;
                      _contentTab = 'all';
                    });
                    _refreshCatalog();
                  },
                )
              else
                LmsClassSectionTab(
                  catalog: _catalog,
                  contextData: _context,
                  classes: classes,
                  sections: sections,
                  canSwitchClassSection: _isStaff,
                  selectedClassId: _classId,
                  selectedSectionId: _sectionId,
                  selectedSubjectId: _subjectId,
                  activeClassNav: _classNav,
                  activeContentTab: _contentTab,
                  activeSort: _sort,
                  isListMode: _isListMode,
                  onApplyClassSection: (cid, sid) {
                    _classId = cid;
                    _sectionId = sid;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onClassNavChanged: (nav) {
                    _classNav = nav;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onSubjectChanged: (sid) {
                    _subjectId = sid;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onContentTabChanged: (t) {
                    _contentTab = t;
                    _page = 1;
                    _refreshCatalog();
                  },
                  onSortChanged: (s) {
                    _sort = s;
                    _refreshCatalog();
                  },
                  onViewModeChanged: (v) => setState(() => _isListMode = v),
                  onOpenCourse: (id, {topicId}) => _openCourse(id, topicId: topicId),
                  onBookmarkItem: _toggleBookmark,
                  onDownloadItem: _downloadItem,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final LmsPalette palette;
  final VoidCallback onTap;

  const _ModePill({required this.icon, required this.label, required this.active, required this.palette, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          gradient: active ? palette.primaryGradient : null,
          color: active ? null : palette.surfaceAlt,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: active ? Colors.transparent : palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: active ? Colors.white : palette.textMuted),
            const SizedBox(width: 7),
            Text(label, style: TextStyle(color: active ? Colors.white : palette.text, fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _LookupDropdown extends StatelessWidget {
  final LmsPalette palette;
  final String hint;
  final String? value;
  final List<Map<String, dynamic>> items;
  final ValueChanged<String?> onChanged;

  const _LookupDropdown({required this.palette, required this.hint, required this.value, required this.items, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final safeVal = items.any((i) => i['code']?.toString() == value) ? value : null;
    final options = <String?>[null, ...items.map((i) => i['code']?.toString())];
    return SizedBox(
      width: 175,
      child: AppSearchableDropdown<String?>(
        value: safeVal,
        hint: hint,
        items: options,
        itemLabel: (code) {
          if (code == null) return hint;
          final match = items.cast<Map>().firstWhere(
                (it) => it['code']?.toString() == code,
                orElse: () => {'label': code},
              );
          return match['label']?.toString() ?? code;
        },
        compact: true,
        isDense: true,
        allowClear: true,
        onChanged: onChanged,
      ),
    );
  }
}
