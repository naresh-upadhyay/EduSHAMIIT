import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_class_section_tab.dart';
import '../widgets/lms_general_tab.dart';
import '../widgets/lms_palette.dart';
import '../widgets/lms_subject_tab.dart';

/// Complete Enterprise LMS Discovery Screen uniting General, Subject,
/// Class-Section modes, unified search + lookup filters, XP summary, and Teacher Studio jump.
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
  int _pageSize = 12;
  bool _isListMode = false;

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
        _api.discoverCatalog(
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
          pageSize: _pageSize,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _context = results[0];
        _filters = results[1];
        _catalog = results[2];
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
        pageSize: _pageSize,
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

  void _resetAllFilters() {
    _debounce?.cancel();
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
      _sort = 'recently_added';
      _page = 1;
    });
    _refreshCatalog();
  }

  int get _activeFilterCount {
    int count = 0;
    if (_search.isNotEmpty) count++;
    if (_category != null && _category!.isNotEmpty) count++;
    if (_contentType != null && _contentType!.isNotEmpty) count++;
    if (_difficulty != null && _difficulty!.isNotEmpty) count++;
    if (_language != null && _language!.isNotEmpty) count++;
    if (_subjectId != null && _subjectId!.isNotEmpty) count++;
    if (_myLearningOnly) count++;
    if (_contentTab != 'all') count++;
    if (_sort != 'recently_added') count++;
    return count;
  }

  String _lookupLabel(List<Map<String, dynamic>> items, String? code) {
    if (code == null || code.isEmpty) return '';
    final match = items.cast<Map>().firstWhere(
          (it) => it['code']?.toString() == code,
          orElse: () => {'label': code},
        );
    return match['label']?.toString() ?? code;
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
              Text(
                'Loading Learning Management System...',
                style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w600),
              ),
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
    final totalCount = (_catalog['total_count'] as num?)?.toInt() ??
        ((_catalog['items'] as List?)?.length ?? 0);
    final activeCount = _activeFilterCount;
    final hasActiveFilters = activeCount > 0;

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
              // 1. Clean Enterprise Header Card + Compact XP Progress & Studio CTA
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: p.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: p.isDark ? 0.22 : 0.04),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: LayoutBuilder(
                  builder: (ctx, c) {
                    final isCompact = c.maxWidth < 860;
                    final titleBlock = Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisSize: isCompact ? MainAxisSize.max : MainAxisSize.min,
                      children: [
                        Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            gradient: p.primaryGradient,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: p.primary.withValues(alpha: 0.25),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.menu_book_rounded, color: Colors.white, size: 25),
                        ),
                        const SizedBox(width: 14),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: p.primary.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'LEARNING PORTAL • COURSE CATALOG',
                                  style: GoogleFonts.dmSans(
                                    color: p.primary,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                'Learning Management System (LMS)',
                                style: GoogleFonts.outfit(
                                  color: p.text,
                                  fontSize: c.maxWidth < 520 ? 18 : 21,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                ),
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
                      borderRadius: BorderRadius.circular(13),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: p.purple.withValues(alpha: 0.14),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.workspace_premium_rounded, color: p.purple, size: 18),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 2,
                                    children: [
                                      Text('Level $lvl', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 12.5)),
                                      Text('$curXp / $nextXp XP', style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w600)),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  SizedBox(
                                    width: c.maxWidth < 460 ? 112 : 138,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: LinearProgressIndicator(
                                        value: nextXp > 0 ? (curXp / nextXp).clamp(0.0, 1.0) : 0.0,
                                        minHeight: 6,
                                        backgroundColor: p.border,
                                        valueColor: AlwaysStoppedAnimation(p.purple),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '🔥 $streak day streak • +$xpWeek XP',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: p.textMuted, fontSize: 10.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(color: p.xpBg, borderRadius: BorderRadius.circular(9)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.star_rounded, color: p.xpGold, size: 14),
                                  const SizedBox(width: 3),
                                  Text(
                                    '$curXp XP',
                                    style: TextStyle(
                                      color: p.isDark ? p.xpGold : const Color(0xFFB45309),
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );

                    final headerActions = Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        xpPanel,
                        Tooltip(
                          message: 'Refresh Catalog',
                          child: OutlinedButton(
                            onPressed: _loadInitial,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: p.surfaceAlt,
                              side: BorderSide(color: p.border),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                              minimumSize: const Size(42, 42),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: Icon(Icons.refresh_rounded, size: 19, color: p.textMuted),
                          ),
                        ),
                        if (_isStaff && widget.studioRoute != null && canOpenStudio)
                          ElevatedButton.icon(
                            key: const ValueKey('lms_studio_btn'),
                            onPressed: () => context.push(widget.studioRoute!).then((_) => _loadInitial()),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: p.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                            ),
                            icon: const Icon(Icons.edit_note_rounded, size: 18),
                            label: const Text('LMS Studio & Assign', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                      ],
                    );

                    if (isCompact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          titleBlock,
                          const SizedBox(height: 14),
                          headerActions,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: titleBlock),
                        const SizedBox(width: 16),
                        headerActions,
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),

              // 2. Unified Discovery Command Bar: Mode Switcher + Search Bar + Filters + Reset Filters
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: p.isDark ? 0.16 : 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Row A: Mode Switcher + Total Count + My Learning Toggle + Reset Filters
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: p.surfaceAlt,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: p.border),
                            ),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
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
                          ),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: p.surfaceAlt,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: p.border),
                                ),
                                child: Text(
                                  '$totalCount course${totalCount == 1 ? '' : 's'}',
                                  style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () {
                                  setState(() {
                                    _myLearningOnly = !_myLearningOnly;
                                    _page = 1;
                                  });
                                  _refreshCatalog();
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.only(left: 11, right: 6, top: 3, bottom: 3),
                                  decoration: BoxDecoration(
                                    color: _myLearningOnly ? p.primary.withValues(alpha: 0.1) : p.surfaceAlt,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: _myLearningOnly ? p.primary : p.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'My Learning Only',
                                        style: TextStyle(
                                          color: _myLearningOnly ? p.primary : p.text,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      SizedBox(
                                        height: 28,
                                        child: Switch.adaptive(
                                          value: _myLearningOnly,
                                          activeThumbColor: Colors.white,
                                          activeTrackColor: p.primary,
                                          onChanged: (v) {
                                            setState(() {
                                              _myLearningOnly = v;
                                              _page = 1;
                                            });
                                            _refreshCatalog();
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                key: const ValueKey('lms_reset_filters_btn'),
                                onPressed: _resetAllFilters,
                                icon: Icon(
                                  Icons.filter_alt_off_rounded,
                                  size: 16,
                                  color: hasActiveFilters ? p.primary : p.textMuted,
                                ),
                                label: Text(
                                  hasActiveFilters ? 'Reset Filters ($activeCount)' : 'Reset Filters',
                                  style: TextStyle(
                                    color: hasActiveFilters ? p.primary : p.textMuted,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: hasActiveFilters
                                      ? p.primary.withValues(alpha: p.isDark ? 0.16 : 0.08)
                                      : p.surfaceAlt,
                                  side: BorderSide(
                                    color: hasActiveFilters ? p.primary.withValues(alpha: 0.55) : p.border,
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                  minimumSize: const Size(0, 36),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Divider(height: 1, color: p.border),
                    const SizedBox(height: 12),

                    // Row B: Modern Search Bar (moved into Command Bar) + Searchable Filters
                    LayoutBuilder(
                      builder: (ctx, c) {
                        final stackFilters = c.maxWidth < 920;
                        final searchBox = TextField(
                          key: const ValueKey('lms_catalog_search_input'),
                          controller: _searchCtrl,
                          onChanged: (v) {
                            _debounce?.cancel();
                            setState(() {});
                            _debounce = Timer(const Duration(milliseconds: 320), () {
                              if (!mounted) return;
                              setState(() {
                                _search = v.trim();
                                _page = 1;
                              });
                              _refreshCatalog();
                            });
                          },
                          onSubmitted: (v) {
                            _debounce?.cancel();
                            setState(() {
                              _search = v.trim();
                              _page = 1;
                            });
                            _refreshCatalog();
                          },
                          style: TextStyle(color: p.text, fontSize: 13.5),
                          decoration: InputDecoration(
                            hintText: 'Search courses, topics, lessons...',
                            hintStyle: TextStyle(color: p.textMuted, fontSize: 13.5),
                            prefixIcon: Icon(Icons.search_rounded, color: p.primary, size: 20),
                            suffixIcon: (_searchCtrl.text.isNotEmpty || _search.isNotEmpty)
                                ? IconButton(
                                    tooltip: 'Clear search',
                                    icon: Icon(Icons.close_rounded, size: 17, color: p.textMuted),
                                    onPressed: () {
                                      _debounce?.cancel();
                                      _searchCtrl.clear();
                                      setState(() {
                                        _search = '';
                                        _page = 1;
                                      });
                                      _refreshCatalog();
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: p.surfaceAlt,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide(color: p.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide(
                                color: _search.isNotEmpty ? p.primary.withValues(alpha: 0.6) : p.border,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide(color: p.primary, width: 1.6),
                            ),
                          ),
                        );

                        final filterDropdowns = Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _LookupDropdown(
                              palette: p,
                              hint: 'All Categories',
                              value: _category,
                              items: categories,
                              onChanged: (v) {
                                setState(() {
                                  _category = v;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                            _LookupDropdown(
                              palette: p,
                              hint: 'All Types',
                              value: _contentType,
                              items: lessonTypes,
                              onChanged: (v) {
                                setState(() {
                                  _contentType = v;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                            if (levels.isNotEmpty)
                              _LookupDropdown(
                                palette: p,
                                hint: 'All Levels',
                                value: _difficulty,
                                items: levels,
                                onChanged: (v) {
                                  setState(() {
                                    _difficulty = v;
                                    _page = 1;
                                  });
                                  _refreshCatalog();
                                },
                              ),
                            if (languages.isNotEmpty)
                              _LookupDropdown(
                                palette: p,
                                hint: 'All Languages',
                                value: _language,
                                items: languages,
                                onChanged: (v) {
                                  setState(() {
                                    _language = v;
                                    _page = 1;
                                  });
                                  _refreshCatalog();
                                },
                              ),
                          ],
                        );

                        if (stackFilters) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              searchBox,
                              const SizedBox(height: 10),
                              filterDropdowns,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              flex: 4,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 260, maxWidth: 480),
                                child: searchBox,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              flex: 6,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: filterDropdowns,
                              ),
                            ),
                          ],
                        );
                      },
                    ),

                    if (hasActiveFilters) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Active:',
                            style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                          if (_search.isNotEmpty)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'Search: "$_search"',
                              onRemove: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _search = '';
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (_category != null && _category!.isNotEmpty)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'Category: ${_lookupLabel(categories, _category)}',
                              onRemove: () {
                                setState(() {
                                  _category = null;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (_contentType != null && _contentType!.isNotEmpty)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'Type: ${_lookupLabel(lessonTypes, _contentType)}',
                              onRemove: () {
                                setState(() {
                                  _contentType = null;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (_difficulty != null && _difficulty!.isNotEmpty)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'Level: ${_lookupLabel(levels, _difficulty)}',
                              onRemove: () {
                                setState(() {
                                  _difficulty = null;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (_language != null && _language!.isNotEmpty)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'Language: ${_lookupLabel(languages, _language)}',
                              onRemove: () {
                                setState(() {
                                  _language = null;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                          if (_myLearningOnly)
                            _ActiveFilterPill(
                              palette: p,
                              label: 'My Learning Only',
                              onRemove: () {
                                setState(() {
                                  _myLearningOnly = false;
                                  _page = 1;
                                });
                                _refreshCatalog();
                              },
                            ),
                        ],
                      ),
                    ],
                  ],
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
                  pageSize: _pageSize,
                  onPageSizeChanged: (sz) {
                    setState(() {
                      _pageSize = sz;
                      _page = 1;
                    });
                    _refreshCatalog();
                  },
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
                  onClearFilters: _resetAllFilters,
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
                  pageSize: _pageSize,
                  onPageChanged: (pg) {
                    _page = pg;
                    _refreshCatalog();
                  },
                  onPageSizeChanged: (sz) {
                    setState(() {
                      _pageSize = sz;
                      _page = 1;
                    });
                    _refreshCatalog();
                  },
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
                    _page = 1;
                    _refreshCatalog();
                  },
                  onViewModeChanged: (v) => setState(() => _isListMode = v),
                  onOpenCourse: (id, {topicId}) => _openCourse(id, topicId: topicId),
                  onBookmarkItem: _toggleBookmark,
                  onClearFilters: _resetAllFilters,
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
                  pageSize: _pageSize,
                  onPageChanged: (pg) {
                    _page = pg;
                    _refreshCatalog();
                  },
                  onPageSizeChanged: (sz) {
                    setState(() {
                      _pageSize = sz;
                      _page = 1;
                    });
                    _refreshCatalog();
                  },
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
                    _page = 1;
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
      width: 162,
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

class _ActiveFilterPill extends StatelessWidget {
  final LmsPalette palette;
  final String label;
  final VoidCallback onRemove;

  const _ActiveFilterPill({
    required this.palette,
    required this.label,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 10, right: 6, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: palette.isDark ? 0.18 : 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: palette.primary,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: onRemove,
            borderRadius: BorderRadius.circular(999),
            child: Icon(Icons.close_rounded, size: 14, color: palette.primary),
          ),
        ],
      ),
    );
  }
}
