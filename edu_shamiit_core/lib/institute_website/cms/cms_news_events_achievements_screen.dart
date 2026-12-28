import 'package:edu_shamiit_core/services/system_lookup_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// Website CMS -> News & Events -> Achievements, Categories, Levels, Gallery & Settings (incl. Birthday CMS).
class WebsiteCmsNewsEventsAchievementsScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialEditId;

  const WebsiteCmsNewsEventsAchievementsScreen({
    super.key,
    this.initialTab = 0,
    this.initialEditId,
  });

  @override
  ConsumerState<WebsiteCmsNewsEventsAchievementsScreen> createState() =>
      _WebsiteCmsNewsEventsAchievementsScreenState();
}

class _WebsiteCmsNewsEventsAchievementsScreenState
    extends ConsumerState<WebsiteCmsNewsEventsAchievementsScreen> {
  late int _tabIndex;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _achievements = [];
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _levels = [];
  List<Map<String, dynamic>> _gallery = [];
  List<Map<String, dynamic>> _campuses = [];

  Map<String, dynamic> _achSettings = {};
  Map<String, dynamic> _annSettings = {};
  Map<String, dynamic> _bdaySettings = {};
  List<Map<String, dynamic>> _bdayWishes = [];

  String _search = '';
  String _categoryFilter = 'all';
  String _levelFilter = 'all';
  String _sessionFilter = 'all';
  String _statusFilter = 'all';
  final String _classFilter = 'all';

  int _page = 1;
  int _pageSize = 10;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 4);
    _loadAll();
  }

  @override
  void didUpdateWidget(WebsiteCmsNewsEventsAchievementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      setState(() => _tabIndex = widget.initialTab.clamp(0, 4));
    }
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.listCmsAchievements(
          category: _categoryFilter,
          level: _levelFilter,
          academicSession: _sessionFilter,
          classGrade: _classFilter,
          status: _statusFilter,
          search: _search,
        ),
        repo.listAchievementCategories(),
        repo.listAchievementLevels(),
        repo.listAchievementGallery(
          category: _categoryFilter,
          academicSession: _sessionFilter,
        ),
        repo.fetchCampuses(),
      ]);
      final settingsData = await repo.getNewsEventsSettings();
      final bdayData = await repo.manageBirthdays();
      if (!mounted) return;
      _achievements = res[0];
      _categories = res[1];
      _levels = res[2];
      _gallery = res[3];
      _campuses = res[4];

      _achSettings = Map<String, dynamic>.from((settingsData['achievement_settings'] as Map?) ?? {});
      _annSettings = Map<String, dynamic>.from((settingsData['announcement_settings'] as Map?) ?? {});
      _bdaySettings = Map<String, dynamic>.from((settingsData['birthday_settings'] as Map?) ?? {});
      _bdayWishes = (bdayData['wishes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

      if (widget.initialEditId != null && widget.initialEditId!.isNotEmpty) {
        final match = _achievements.where((a) => '${a['id']}' == widget.initialEditId).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _openAchievementEditor(id: '${match['id']}');
          });
        }
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAchievementEditor({String? id}) async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    Map<String, dynamic>? detail;
    if (id != null && id.isNotEmpty) {
      detail = await repo.getCmsAchievementDetail(id);
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AchievementEditorDialog(
        detail: detail,
        categories: _categories,
        levels: _levels,
        campuses: _campuses,
        allAchievements: _achievements,
      ),
    );
    if (saved == true) {
      invalidateAllPublicWebsiteProviders(ref);
      await _loadAll();
    }
  }

  Future<void> _handleAction(Map<String, dynamic> row, String action) async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    final id = '${row['id']}';
    try {
      if (action == 'edit') {
        await _openAchievementEditor(id: id);
        return;
      }
      if (action == 'view') {
        final slug = (row['slug'] ?? id).toString();
        context.go('/news-events/achievements/$slug');
        return;
      }
      if (action == 'duplicate') {
        await repo.duplicateCmsAchievement(id);
        _snack('Achievement duplicated as draft');
      } else if (action == 'publish' || action == 'unpublish' || action == 'archive') {
        final full = await repo.getCmsAchievementDetail(id);
        final item = Map<String, dynamic>.from((full['item'] as Map?) ?? row);
        item['workflow_status'] = action == 'publish'
            ? 'published'
            : (action == 'archive' ? 'archived' : 'draft');
        await repo.upsertCmsAchievementFull(item);
        _snack('Status updated to ${item['workflow_status']}');
      } else if (action == 'delete') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Achievement'),
            content: Text('Delete "${row['title']}" permanently?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: CmsColors.rose),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        await repo.deleteCmsAchievement(id);
        _snack('Achievement deleted');
      }
      invalidateAllPublicWebsiteProviders(ref);
      await _loadAll();
    } catch (e) {
      _snack('Action failed: $e', isError: true);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? CmsColors.rose : CmsColors.emerald,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    return Scaffold(
      backgroundColor: ct.bg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CMSPageHeader(
              icon: Icons.emoji_events_rounded,
              title: 'News & Events — Achievements & Recognition',
              subtitle:
                  'Manage student & school achievements, categories, levels, ceremony galleries, display privacy, and Campus Life Birthday controls.',
              breadcrumbs: const [
                ('Website CMS', '/admin/website'),
                ('News & Events', '/admin/website/news-events/achievements'),
                ('Achievements', null),
              ],
              actions: [
                OutlinedButton.icon(
                  onPressed: () => context.go('/news-events/achievements'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('View Achievements'),
                ),
                FilledButton.icon(
                  onPressed: () => _openAchievementEditor(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Achievement'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            CMSPillTabBar(
              selectedIndex: _tabIndex,
              onSelected: (i) {
                setState(() => _tabIndex = i);
                if (i == 0) context.go('/admin/website/news-events/achievements');
                if (i == 1) context.go('/admin/website/news-events/achievement-categories');
                if (i == 2) context.go('/admin/website/news-events/achievement-levels');
                if (i == 3) context.go('/admin/website/news-events/achievement-gallery');
                if (i == 4) context.go('/admin/website/news-events/achievement-settings');
              },
              tabs: [
                ('Achievements', Icons.emoji_events_outlined, '${_achievements.length}'),
                ('Achievement Categories', Icons.category_outlined, '${_categories.length}'),
                ('Achievement Levels', Icons.workspace_premium_outlined, '${_levels.length}'),
                ('Achievement Gallery', Icons.photo_library_outlined, '${_gallery.length}'),
                ('Settings & Birthdays', Icons.tune_rounded, null),
              ],
            ),
            const SizedBox(height: 18),
            if (_loading)
              const CMSLoadingState(label: 'Loading achievements module...')
            else if (_error != null)
              CMSErrorState(message: _error!, onRetry: _loadAll)
            else if (_tabIndex == 0)
              _buildAchievementsListTab(ct)
            else if (_tabIndex == 1)
              _buildCategoriesTab(ct)
            else if (_tabIndex == 2)
              _buildLevelsTab(ct)
            else if (_tabIndex == 3)
              _buildGalleryTab(ct)
            else
              _buildSettingsAndBirthdaysTab(ct),
          ],
        ),
      ),
    );
  }

  Widget _buildAchievementsListTab(CmsTheme ct) {
    final total = _achievements.length;
    final published = _achievements.where((e) => e['workflow_status'] == 'published').length;
    final academic = _achievements.where((e) => '${e['category'] ?? ''}'.toLowerCase() == 'academic').length;
    final featured = _achievements.where((e) => e['is_featured'] == true).length;
    final start = (_page - 1) * _pageSize;
    final visible = _achievements.skip(start).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (_, box) {
            final cols = box.maxWidth > 900 ? 4 : (box.maxWidth > 550 ? 2 : 1);
            final w = (box.maxWidth - (cols - 1) * 14) / cols;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: w,
                  child: CMSStatCard(
                    label: 'Total Achievements',
                    value: '$total',
                    badge: 'All Categories',
                    icon: Icons.emoji_events_rounded,
                    accent: CmsColors.primary,
                    tint: const Color(0xFFEEF4FF),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: CMSStatCard(
                    label: 'Published',
                    value: '$published',
                    badge: 'Live',
                    icon: Icons.public_rounded,
                    accent: CmsColors.emerald,
                    tint: const Color(0xFFECFDF5),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: CMSStatCard(
                    label: 'Academic',
                    value: '$academic',
                    badge: 'Olympiads',
                    icon: Icons.school_rounded,
                    accent: CmsColors.purple,
                    tint: const Color(0xFFF3E8FF),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: CMSStatCard(
                    label: 'Featured Showcase',
                    value: '$featured',
                    badge: 'Spotlight',
                    icon: Icons.star_rounded,
                    accent: CmsColors.amber,
                    tint: const Color(0xFFFFFBEB),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        CMSFilterBar(
          children: [
            CMSSearchField(
              initialValue: _search,
              hint: 'Search achievements...',
              width: 220,
              onChanged: (v) {
                _search = v;
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ACHIEVEMENT_CATEGORY',
              value: _categoryFilter,
              includeAllOption: true,
              allLabel: 'All Categories',
              width: 175,
              extraFallbackOptions: _categories.map((c) => SystemLookupOption(code: '${c['name']}', label: '${c['name']}')).toList(),
              onChanged: (v) {
                _categoryFilter = v ?? 'all';
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ACHIEVEMENT_LEVEL',
              value: _levelFilter,
              includeAllOption: true,
              allLabel: 'All Levels',
              width: 180,
              extraFallbackOptions: _levels.map((l) => SystemLookupOption(code: '${l['name']}', label: '${l['name']}')).toList(),
              onChanged: (v) {
                _levelFilter = v ?? 'all';
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ACADEMIC_YEAR',
              value: _sessionFilter,
              includeAllOption: true,
              allLabel: 'All Sessions',
              width: 150,
              onChanged: (v) {
                _sessionFilter = v ?? 'all';
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'CMS_WORKFLOW_STATUS',
              value: _statusFilter,
              includeAllOption: true,
              allLabel: 'All Statuses',
              width: 155,
              onChanged: (v) {
                _statusFilter = v ?? 'all';
                _loadAll();
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        CMSDataTable(
          totalCount: _achievements.length,
          page: _page,
          pageSize: _pageSize,
          onPageChanged: (p) => setState(() => _page = p),
          onPageSizeChanged: (s) => setState(() {
            _pageSize = s;
            _page = 1;
          }),
          columns: const [
            'Achievement',
            'Category',
            'Level',
            'Date',
            'Session',
            'Featured',
            'Students',
            'Status',
            'Actions',
          ],
          rows: visible.map((r) {
            return [
              SizedBox(
                width: 240,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${r['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark, fontSize: 13)),
                    Text('ID: ${'${r['id']}'.substring(0, 8)} · ${r['class_grade'] ?? 'All Classes'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: ct.textMuted)),
                  ],
                ),
              ),
              Text('${r['category'] ?? 'Academic'}', style: TextStyle(fontSize: 12.5, color: ct.textDark)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: CmsColors.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                child: Text('${r['achievement_level'] ?? ''}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ct.primary)),
              ),
              Text('${r['achievement_date'] ?? ''}', style: TextStyle(fontSize: 12, color: ct.textMuted)),
              Text('${r['academic_session'] ?? '2026-27'}', style: TextStyle(fontSize: 12, color: ct.textDark)),
              Icon(r['is_featured'] == true ? Icons.star_rounded : Icons.star_border_rounded, size: 18, color: r['is_featured'] == true ? CmsColors.amber : ct.textMuted),
              Text('${r['student_count'] ?? 0}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
              CMSStatusBadge(status: '${r['workflow_status'] ?? 'draft'}'),
              CMSActionMenu(
                actions: [
                  ('edit', 'Edit Achievement', Icons.edit_outlined, null),
                  ('view', 'View Public Detail', Icons.open_in_new_rounded, null),
                  ('duplicate', 'Duplicate', Icons.copy_rounded, null),
                  if (r['workflow_status'] != 'published')
                    ('publish', 'Publish Now', Icons.publish_rounded, CmsColors.emerald)
                  else
                    ('unpublish', 'Move to Draft', Icons.unpublished_outlined, null),
                  ('archive', 'Archive', Icons.archive_outlined, null),
                  ('delete', 'Delete', Icons.delete_outline_rounded, CmsColors.rose),
                ],
                onSelected: (a) => _handleAction(r, a),
              ),
            ];
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildCategoriesTab(CmsTheme ct) {
    return CMSSectionCard(
      title: 'Achievement Categories',
      subtitle: 'Academic, Sports, Arts & Culture, Co-curricular, and Other categories displayed on public website.',
      trailing: FilledButton.icon(
        onPressed: () => _openCategoryDialog(),
        icon: const Icon(Icons.add_rounded, size: 17),
        label: const Text('Add Category'),
      ),
      child: CMSDataTable(
        totalCount: _categories.length,
        page: 1,
        pageSize: 50,
        onPageChanged: (_) {},
        columns: const ['Order', 'Name', 'Slug', 'Usage', 'Visible', 'Status', 'Actions'],
        rows: _categories.map((c) {
          final isSystem = c['is_system'] == true;
          return [
            Text('${c['display_order'] ?? 0}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${c['name'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
                if ('${c['description'] ?? ''}'.isNotEmpty)
                  Text('${c['description']}', style: TextStyle(fontSize: 11, color: ct.textMuted)),
              ],
            ),
            Text('${c['slug'] ?? ''}', style: TextStyle(fontSize: 12, color: ct.textMuted)),
            Text('${c['usage_count'] ?? 0} records', style: TextStyle(fontSize: 12, color: ct.primary, fontWeight: FontWeight.w600)),
            CMSStatusBadge(status: c['is_public_visible'] == true ? 'Visible' : 'Hidden'),
            CMSStatusBadge(status: c['is_active'] == true ? 'Active' : 'Inactive'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openCategoryDialog(existing: c)),
                if (!isSystem)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: CmsColors.rose),
                    onPressed: () async {
                      await ref.read(websiteCmsRepositoryProvider).deleteAchievementCategory('${c['id']}');
                      await _loadAll();
                    },
                  ),
              ],
            ),
          ];
        }).toList(),
      ),
    );
  }

  Future<void> _openCategoryDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: '${existing?['name'] ?? ''}');
    final descCtrl = TextEditingController(text: '${existing?['description'] ?? ''}');
    final orderCtrl = TextEditingController(text: '${existing?['display_order'] ?? (_categories.length + 1)}');
    bool isActive = existing?['is_active'] ?? true;
    bool isPublic = existing?['is_public_visible'] ?? true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'Add Achievement Category' : 'Edit Category'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CMSFormField(label: 'Category Name *', controller: nameCtrl),
                const SizedBox(height: 12),
                CMSFormField(label: 'Description', controller: descCtrl, maxLines: 2),
                const SizedBox(height: 12),
                CMSFormField(label: 'Display Order', controller: orderCtrl),
                SwitchListTile(value: isActive, title: const Text('Active'), onChanged: (v) => setS(() => isActive = v)),
                SwitchListTile(value: isPublic, title: const Text('Public Website Visible'), onChanged: (v) => setS(() => isPublic = v)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await ref.read(websiteCmsRepositoryProvider).upsertAchievementCategory({
                  if (existing != null) 'id': existing['id'],
                  'name': nameCtrl.text.trim(),
                  'description': descCtrl.text.trim(),
                  'display_order': int.tryParse(orderCtrl.text.trim()) ?? 10,
                  'is_active': isActive,
                  'is_public_visible': isPublic,
                });
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save Category'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
    orderCtrl.dispose();
    if (saved == true) {
      invalidateAllPublicWebsiteProviders(ref);
      await _loadAll();
    }
  }

  Widget _buildLevelsTab(CmsTheme ct) {
    return CMSSectionCard(
      title: 'Achievement Levels',
      subtitle: 'Configure International, National, State, District, Inter-School & School levels and badge colors.',
      trailing: FilledButton.icon(
        onPressed: () => _openLevelDialog(),
        icon: const Icon(Icons.add_rounded, size: 17),
        label: const Text('Add Level'),
      ),
      child: CMSDataTable(
        totalCount: _levels.length,
        page: 1,
        pageSize: 50,
        onPageChanged: (_) {},
        columns: const ['Order', 'Level Name', 'Badge Preview', 'Public Visible', 'Status', 'Actions'],
        rows: _levels.map((l) {
          final bg = parseWebsiteHexColor('${l['badge_color'] ?? '#DBEAFE'}', const Color(0xFFDBEAFE));
          final fg = parseWebsiteHexColor('${l['text_color'] ?? '#1D4ED8'}', const Color(0xFF1D4ED8));
          return [
            Text('${l['display_order'] ?? 0}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
            Text('${l['name'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
              child: Text('${l['name'] ?? ''}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
            ),
            CMSStatusBadge(status: l['is_public_visible'] == true ? 'Visible' : 'Hidden'),
            CMSStatusBadge(status: l['is_active'] == true ? 'Active' : 'Inactive'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openLevelDialog(existing: l)),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: CmsColors.rose),
                  onPressed: () async {
                    await ref.read(websiteCmsRepositoryProvider).deleteAchievementLevel('${l['id']}');
                    await _loadAll();
                  },
                ),
              ],
            ),
          ];
        }).toList(),
      ),
    );
  }

  Future<void> _openLevelDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: '${existing?['name'] ?? ''}');
    final orderCtrl = TextEditingController(text: '${existing?['display_order'] ?? (_levels.length + 1)}');
    final bgCtrl = TextEditingController(text: '${existing?['badge_color'] ?? '#DBEAFE'}');
    final fgCtrl = TextEditingController(text: '${existing?['text_color'] ?? '#1D4ED8'}');
    bool isActive = existing?['is_active'] ?? true;
    bool isPublic = existing?['is_public_visible'] ?? true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'Add Achievement Level' : 'Edit Achievement Level'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CMSFormField(label: 'Level Name *', controller: nameCtrl),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: CMSFormField(label: 'Badge BG Hex', controller: bgCtrl)),
                    const SizedBox(width: 10),
                    Expanded(child: CMSFormField(label: 'Badge Text Hex', controller: fgCtrl)),
                  ],
                ),
                const SizedBox(height: 10),
                CMSFormField(label: 'Display Order', controller: orderCtrl),
                SwitchListTile(value: isActive, title: const Text('Active'), onChanged: (v) => setS(() => isActive = v)),
                SwitchListTile(value: isPublic, title: const Text('Public Visible'), onChanged: (v) => setS(() => isPublic = v)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await ref.read(websiteCmsRepositoryProvider).upsertAchievementLevel({
                  if (existing != null) 'id': existing['id'],
                  'name': nameCtrl.text.trim(),
                  'badge_color': bgCtrl.text.trim(),
                  'text_color': fgCtrl.text.trim(),
                  'display_order': int.tryParse(orderCtrl.text.trim()) ?? 10,
                  'is_active': isActive,
                  'is_public_visible': isPublic,
                });
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save Level'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    orderCtrl.dispose();
    bgCtrl.dispose();
    fgCtrl.dispose();
    if (saved == true) {
      invalidateAllPublicWebsiteProviders(ref);
      await _loadAll();
    }
  }

  Widget _buildGalleryTab(CmsTheme ct) {
    return CMSSectionCard(
      title: 'Achievement Gallery Manager',
      subtitle: 'Reuses Media Library assets with captions, alt text, cover selection, and consent status.',
      trailing: FilledButton.icon(
        onPressed: _achievements.isEmpty ? null : () => _openAddGalleryMediaDialog(),
        icon: const Icon(Icons.add_a_photo_outlined, size: 17),
        label: const Text('Add Media to Achievement'),
      ),
      child: _gallery.isEmpty
          ? const CMSEmptyState(
              icon: Icons.photo_library_outlined,
              title: 'No Achievement Photos Uploaded Yet',
              message: 'Select any achievement and upload award ceremony photos, certificates, or videos from Media Library.',
            )
          : Wrap(
              spacing: 14,
              runSpacing: 14,
              children: _gallery.map((g) {
                return Container(
                  width: 240,
                  decoration: BoxDecoration(
                    color: ct.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: g['is_cover'] == true ? ct.primary : ct.border, width: g['is_cover'] == true ? 2 : 1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          SizedBox(
                            height: 140,
                            width: double.infinity,
                            child: WebsiteMediaImage(url: '${g['media_url'] ?? ''}', fit: BoxFit.cover),
                          ),
                          if (g['is_cover'] == true)
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: ct.primary, borderRadius: BorderRadius.circular(6)),
                                child: const Text('COVER', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                              ),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${g['achievement_title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                            Text('${g['caption'] ?? g['media_kind'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: ct.textMuted)),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (g['is_cover'] != true)
                                  TextButton(
                                    onPressed: () async {
                                      await ref.read(websiteCmsRepositoryProvider).upsertAchievementGalleryItem({
                                        'id': g['id'],
                                        'achievement_id': g['achievement_id'],
                                        'is_cover': true,
                                      });
                                      await _loadAll();
                                    },
                                    child: const Text('Set Cover', style: TextStyle(fontSize: 11)),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 17, color: CmsColors.rose),
                                  onPressed: () async {
                                    await ref.read(websiteCmsRepositoryProvider).deleteAchievementGalleryItem('${g['id']}');
                                    await _loadAll();
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  Future<void> _openAddGalleryMediaDialog() async {
    String selectedAchId = '${_achievements.first['id']}';
    String mediaUrl = '';
    String mediaKind = 'image';
    final capCtrl = TextEditingController();
    final altCtrl = TextEditingController();
    bool isCover = false;
    bool consent = true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Add Media to Achievement Gallery'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>(
                    label: 'Achievement',
                    value: selectedAchId,
                    items: _achievements.map((a) => '${a['id']}').toList(),
                    itemLabel: (id) => '${_achievements.where((a) => '${a['id']}' == id).firstOrNull?['title'] ?? id}',
                    onChanged: (v) {
                      if (v != null) setS(() => selectedAchId = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  CMSInlineImageField(
                    label: 'Select / Upload Image from Media Library',
                    initialValue: mediaUrl,
                    onChanged: (v) => setS(() => mediaUrl = v),
                  ),
                  const SizedBox(height: 10),
                  CMSFormField(label: 'Caption', controller: capCtrl),
                  const SizedBox(height: 10),
                  CMSFormField(label: 'Alt Text', controller: altCtrl),
                  CheckboxListTile(value: isCover, title: const Text('Set as Cover Image'), onChanged: (v) => setS(() => isCover = v ?? false)),
                  CheckboxListTile(value: consent, title: const Text('Student / Guardian Consent Verified'), onChanged: (v) => setS(() => consent = v ?? true)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (mediaUrl.trim().isEmpty) return;
                await ref.read(websiteCmsRepositoryProvider).upsertAchievementGalleryItem({
                  'achievement_id': selectedAchId,
                  'media_kind': mediaKind,
                  'media_url': mediaUrl.trim(),
                  'caption': capCtrl.text.trim(),
                  'alt_text': altCtrl.text.trim(),
                  'is_cover': isCover,
                  'consent_verified': consent,
                });
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Add to Gallery'),
            ),
          ],
        ),
      ),
    );
    capCtrl.dispose();
    altCtrl.dispose();
    if (saved == true) {
      invalidateAllPublicWebsiteProviders(ref);
      await _loadAll();
    }
  }

  Widget _buildSettingsAndBirthdaysTab(CmsTheme ct) {
    Widget switchTile(Map<String, dynamic> target, String key, String title, String subtitle) {
      return SwitchListTile(
        value: target[key] == true,
        title: Text(title, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: ct.textDark)),
        subtitle: Text(subtitle, style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
        onChanged: (v) => setState(() => target[key] = v),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CMSSectionCard(
          title: 'Achievement Public Website & Student Privacy Settings',
          trailing: FilledButton.icon(
            onPressed: () async {
              await ref.read(websiteCmsRepositoryProvider).saveNewsEventsSettings({
                'achievement_settings': _achSettings,
                'announcement_settings': _annSettings,
                'birthday_settings': _bdaySettings,
              });
              invalidateAllPublicWebsiteProviders(ref);
              _snack('Settings saved successfully');
            },
            icon: const Icon(Icons.save_rounded, size: 17),
            label: const Text('Save All Settings'),
          ),
          child: Column(
            children: [
              switchTile(_achSettings, 'enable_achievements_page', 'Enable Achievements Page', 'Expose /news-events/achievements publicly.'),
              switchTile(_achSettings, 'enable_academic_category', 'Enable Academic Achievements Category', 'Expose /news-events/achievements/academic publicly.'),
              switchTile(_achSettings, 'show_statistics', 'Show Achievement Highlights Statistics', 'Show dynamic achievement count counters in sidebar.'),
              switchTile(_achSettings, 'show_featured_achievement', 'Show Featured Achievement Banner', 'Pin top featured achievement at top of Achievements page.'),
              switchTile(_achSettings, 'show_principal_message', 'Show Principal Appreciation Message', 'Display Principal quote block on Achievement Details.'),
              switchTile(_achSettings, 'show_student_names', 'Show Winning Student Names', 'Respect privacy by toggling public display of student names.'),
              switchTile(_achSettings, 'show_student_photos', 'Show Winning Student Photos', 'Display student avatars where consent exists.'),
              switchTile(_achSettings, 'require_consent_for_photos', 'Require Parent/Student Consent for Public Display', 'Strictly hides student details/photos without consent.'),
              switchTile(_achSettings, 'show_class_section', 'Show Class & Section on Public Achievements', 'Display class/grade alongside student names.'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CMSSectionCard(
          title: 'Campus Life — Birthday Celebrations Settings',
          subtitle: 'Automatically celebrates student birthdays from ERP profiles. Future birthdays are strictly hidden on public pages.',
          child: Column(
            children: [
              switchTile(_bdaySettings, 'enable_birthday_page', 'Enable Campus Life Birthday Page', 'Expose /campus-life/birthday on navigation & website.'),
              switchTile(_bdaySettings, 'auto_popup_today', 'Auto Spotlight Banner When Today Has Birthdays', 'Highlights today\'s celebrating students automatically.'),
              switchTile(_bdaySettings, 'show_student_photos', 'Show Student Photos', 'Uses ERP profile photos respecting Media Library consent.'),
              switchTile(_bdaySettings, 'require_consent_for_photos', 'Enforce Media Consent Check', 'Hides student photographs lacking verified consent.'),
              switchTile(_bdaySettings, 'enable_wishes', 'Allow Visitors to Send Birthday Wishes', 'Enables public birthday wishes submission modal.'),
              switchTile(_bdaySettings, 'require_wish_approval', 'Require Moderator Approval Before Publishing Wishes', 'Holds incoming wishes in pending moderation queue.'),
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded, color: CmsColors.emerald),
                title: Text('Hide Future Birthdays (Enforced Policy)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: ct.heading)),
                subtitle: const Text('Future dates (> current date) are never returned or exposed by public birthday APIs.'),
                trailing: const CMSStatusBadge(status: 'Published'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        CMSSectionCard(
          title: 'Birthday Wishes Moderation (${_bdayWishes.length})',
          child: _bdayWishes.isEmpty
              ? const Text('No public birthday wishes submitted yet.')
              : Column(
                  children: _bdayWishes.map((w) {
                    final approved = w['is_approved'] == true;
                    return ListTile(
                      title: Text('${w['sender_name']} → ${w['student_name']}'),
                      subtitle: Text('${w['message']} (${w['wish_date']})'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: approved,
                            onChanged: (v) async {
                              await ref.read(websiteCmsRepositoryProvider).manageBirthdays(
                                action: 'approve_wish',
                                payload: {'id': w['id'], 'is_approved': v, 'is_public': v},
                              );
                              await _loadAll();
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose),
                            onPressed: () async {
                              await ref.read(websiteCmsRepositoryProvider).manageBirthdays(
                                action: 'delete_wish',
                                payload: {'id': w['id']},
                              );
                              await _loadAll();
                            },
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }
}

class _AchievementEditorDialog extends ConsumerStatefulWidget {
  final Map<String, dynamic>? detail;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> levels;
  final List<Map<String, dynamic>> campuses;
  final List<Map<String, dynamic>> allAchievements;

  const _AchievementEditorDialog({
    required this.detail,
    required this.categories,
    required this.levels,
    required this.campuses,
    required this.allAchievements,
  });

  @override
  ConsumerState<_AchievementEditorDialog> createState() => _AchievementEditorDialogState();
}

class _AchievementEditorDialogState extends ConsumerState<_AchievementEditorDialog> {
  final _titleCtrl = TextEditingController();
  final _slugCtrl = TextEditingController();
  final _classCtrl = TextEditingController();
  final _shortCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final _altCtrl = TextEditingController();
  final _capCtrl = TextEditingController();
  final _compCtrl = TextEditingController();
  final _orgCtrl = TextEditingController();
  final _venueCtrl = TextEditingController();
  final _rankCtrl = TextEditingController();
  final _partDetailsCtrl = TextEditingController();
  final _partCountCtrl = TextEditingController();
  final _princNameCtrl = TextEditingController();
  final _princDesigCtrl = TextEditingController();
  final _princMsgCtrl = TextEditingController();
  final _seoTitleCtrl = TextEditingController();
  final _seoDescCtrl = TextEditingController();
  final _seoKeywordsCtrl = TextEditingController();
  final _seoUrlCtrl = TextEditingController();

  String _category = 'Academic';
  String _level = 'National Level';
  String _session = '2026-27';
  String _campusId = 'all';
  String _featuredImageUrl = '';
  String _thumbnailUrl = '';
  String _ogImageUrl = '';
  String _princPhotoUrl = '';
  String _compDate = '';
  bool _isFeatured = false;
  bool _princEnabled = false;
  bool _saving = false;

  late List<String> _highlights;
  late List<Map<String, dynamic>> _students;
  late List<Map<String, dynamic>> _gallery;
  late List<Map<String, dynamic>> _documents;
  late List<String> _relatedIds;

  List<Map<String, dynamic>> _studentSearchResults = [];
  String _studentQuery = '';

  @override
  void initState() {
    super.initState();
    final item = Map<String, dynamic>.from((widget.detail?['item'] as Map?) ?? {});
    _titleCtrl.text = '${item['title'] ?? ''}';
    _slugCtrl.text = '${item['slug'] ?? ''}';
    _classCtrl.text = '${item['class_grade'] ?? ''}';
    _shortCtrl.text = '${item['short_description'] ?? item['summary'] ?? ''}';
    _bodyCtrl.text = '${item['body_md'] ?? ''}';
    _altCtrl.text = '${item['image_alt'] ?? ''}';
    _capCtrl.text = '${item['image_caption'] ?? ''}';
    _compCtrl.text = '${item['competition_name'] ?? ''}';
    _orgCtrl.text = '${item['organizer'] ?? ''}';
    _venueCtrl.text = '${item['venue'] ?? ''}';
    _rankCtrl.text = '${item['position_rank'] ?? ''}';
    _partDetailsCtrl.text = '${item['participation_details'] ?? ''}';
    _partCountCtrl.text = item['participants_count'] != null ? '${item['participants_count']}' : '';
    _princNameCtrl.text = '${item['principal_name'] ?? ''}';
    _princDesigCtrl.text = '${item['principal_designation'] ?? 'Principal'}';
    _princMsgCtrl.text = '${item['principal_message'] ?? ''}';
    _seoTitleCtrl.text = '${item['seo_title'] ?? ''}';
    _seoDescCtrl.text = '${item['seo_description'] ?? ''}';
    _seoUrlCtrl.text = '${item['seo_url'] ?? ''}';
    _seoKeywordsCtrl.text = (item['seo_keywords'] as List? ?? const []).join(', ');

    _category = '${item['category'] ?? 'Academic'}';
    _level = '${item['achievement_level'] ?? 'National Level'}';
    _session = '${item['academic_session'] ?? '2026-27'}';
    _campusId = item['campus_id'] != null ? '${item['campus_id']}' : 'all';
    _featuredImageUrl = '${item['featured_image_url'] ?? item['image_url'] ?? ''}';
    _thumbnailUrl = '${item['thumbnail_url'] ?? ''}';
    _ogImageUrl = '${item['og_image_url'] ?? ''}';
    _princPhotoUrl = '${item['principal_photo_url'] ?? ''}';
    _compDate = '${item['competition_date'] ?? item['effective_date'] ?? DateTime.now().toIso8601String().substring(0, 10)}';
    _isFeatured = item['is_featured'] == true;
    _princEnabled = item['principal_message_enabled'] == true;

    _highlights = (item['achievement_highlights'] as List? ?? const []).map((e) => '$e').toList();
    _students = (widget.detail?['students'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    _gallery = (widget.detail?['gallery'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    _documents = (widget.detail?['documents'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    _relatedIds = (widget.detail?['related_ids'] as List? ?? const []).map((e) => '$e').toList();

    _runStudentSearch();
  }

  Future<void> _runStudentSearch() async {
    try {
      final rows = await ref.read(websiteCmsRepositoryProvider).searchStudents(search: _studentQuery);
      if (mounted) setState(() => _studentSearchResults = rows);
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final c in [
      _titleCtrl, _slugCtrl, _classCtrl, _shortCtrl, _bodyCtrl, _altCtrl, _capCtrl,
      _compCtrl, _orgCtrl, _venueCtrl, _rankCtrl, _partDetailsCtrl, _partCountCtrl,
      _princNameCtrl, _princDesigCtrl, _princMsgCtrl, _seoTitleCtrl, _seoDescCtrl,
      _seoKeywordsCtrl, _seoUrlCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save(String status) async {
    if (_titleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Achievement title is required')));
      return;
    }
    setState(() => _saving = true);
    try {
      final item = widget.detail?['item'] as Map?;
      await ref.read(websiteCmsRepositoryProvider).upsertCmsAchievementFull({
        if (item?['id'] != null) 'id': item!['id'],
        'title': _titleCtrl.text.trim(),
        'slug': _slugCtrl.text.trim().isEmpty ? null : _slugCtrl.text.trim(),
        'category': _category,
        'achievement_level': _level,
        'class_grade': _classCtrl.text.trim(),
        'academic_session': _session,
        'campus_id': _campusId == 'all' ? null : _campusId,
        'short_description': _shortCtrl.text.trim(),
        'body_md': _bodyCtrl.text.trim(),
        'featured_image_url': _featuredImageUrl.isEmpty ? null : _featuredImageUrl,
        'thumbnail_url': _thumbnailUrl.isEmpty ? (_featuredImageUrl.isEmpty ? null : _featuredImageUrl) : _thumbnailUrl,
        'image_alt': _altCtrl.text.trim(),
        'image_caption': _capCtrl.text.trim(),
        'competition_name': _compCtrl.text.trim(),
        'organizer': _orgCtrl.text.trim(),
        'competition_date': _compDate.isEmpty ? null : _compDate,
        'venue': _venueCtrl.text.trim(),
        'participation_details': _partDetailsCtrl.text.trim(),
        'position_rank': _rankCtrl.text.trim(),
        'participants_count': int.tryParse(_partCountCtrl.text.trim()),
        'achievement_highlights': _highlights.where((h) => h.trim().isNotEmpty).toList(),
        'principal_message_enabled': _princEnabled,
        'principal_name': _princNameCtrl.text.trim(),
        'principal_designation': _princDesigCtrl.text.trim(),
        'principal_photo_url': _princPhotoUrl.isEmpty ? null : _princPhotoUrl,
        'principal_message': _princMsgCtrl.text.trim(),
        'is_featured': _isFeatured,
        'workflow_status': status,
        'seo_title': _seoTitleCtrl.text.trim(),
        'seo_description': _seoDescCtrl.text.trim(),
        'seo_url': _seoUrlCtrl.text.trim(),
        'og_image_url': _ogImageUrl.isEmpty ? null : _ogImageUrl,
        'seo_keywords': _seoKeywordsCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
        'students': _students,
        'gallery': _gallery,
        'documents': _documents,
        'related_ids': _relatedIds,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e'), backgroundColor: CmsColors.rose));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final catNames = widget.categories.map((e) => '${e['name']}').toList();
    if (!catNames.contains(_category)) catNames.insert(0, _category);
    final levelNames = widget.levels.map((e) => '${e['name']}').toList();
    if (!levelNames.contains(_level)) levelNames.insert(0, _level);
    final currentId = '${(widget.detail?['item'] as Map?)?['id'] ?? ''}';
    final relatedChoices = widget.allAchievements.where((a) => '${a['id']}' != currentId).toList();

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: ct.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 800),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: ct.border))),
              child: Row(
                children: [
                  Icon(Icons.emoji_events_rounded, color: ct.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.detail == null ? 'Add Achievement (10-Section Studio)' : 'Edit Achievement',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ct.heading),
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSSectionCard(
                      title: '1. Basic Information',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(flex: 2, child: CMSFormField(label: 'Achievement Title *', controller: _titleCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'URL Slug', controller: _slugCtrl)),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: AppSearchableDropdown<String>(
                                  label: 'Category',
                                  value: _category,
                                  items: catNames,
                                  itemLabel: (v) => v,
                                  onChanged: (v) => setState(() => _category = v ?? 'Academic'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: AppSearchableDropdown<String>(
                                  label: 'Achievement Level',
                                  value: _level,
                                  items: levelNames,
                                  itemLabel: (v) => v,
                                  onChanged: (v) => setState(() => _level = v ?? 'National Level'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'Class / Grade', controller: _classCtrl, hint: 'e.g. Class X or Classes VIII-X')),
                            ],
                          ),
                          const SizedBox(height: 12),
                          CMSFormField(label: 'Short Description', controller: _shortCtrl, maxLines: 2),
                          const SizedBox(height: 12),
                          CMSRichTextEditor(label: 'Full Description', controller: _bodyCtrl, minLines: 4),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '2. Achievement Image',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: CMSInlineImageField(label: 'Main Featured Image', initialValue: _featuredImageUrl, onChanged: (v) => setState(() => _featuredImageUrl = v))),
                              const SizedBox(width: 12),
                              Expanded(child: CMSInlineImageField(label: 'Thumbnail', initialValue: _thumbnailUrl, onChanged: (v) => setState(() => _thumbnailUrl = v))),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: CMSFormField(label: 'Image Alt Text', controller: _altCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'Image Caption', controller: _capCtrl)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '3. Competition Details & Highlights',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: CMSFormField(label: 'Competition Name', controller: _compCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'Organizer', controller: _orgCtrl)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  initialValue: _compDate,
                                  decoration: const InputDecoration(labelText: 'Competition Date (YYYY-MM-DD)', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) => _compDate = v,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: CMSFormField(label: 'Venue', controller: _venueCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'Position / Rank', controller: _rankCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'Participants Count', controller: _partCountCtrl)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          CMSFormField(label: 'Participation Details', controller: _partDetailsCtrl, maxLines: 2),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Text('Key Highlights', style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                              const Spacer(),
                              OutlinedButton.icon(
                                onPressed: () => setState(() => _highlights.add('')),
                                icon: const Icon(Icons.add_rounded, size: 15),
                                label: const Text('Add Highlight'),
                              ),
                            ],
                          ),
                          for (int i = 0; i < _highlights.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: _highlights[i],
                                      decoration: const InputDecoration(hintText: 'e.g. Secured All-India Rank 1 & Gold Medal', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _highlights[i] = v,
                                    ),
                                  ),
                                  IconButton(icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose), onPressed: () => setState(() => _highlights.removeAt(i))),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '4. Winning Students (Linked to Student Management)',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(() => _students.add({
                              'student_name': '',
                              'class_name': '',
                              'section_name': '',
                              'award_received': '',
                              'consent_verified': true,
                              'is_external': true,
                            })),
                        icon: const Icon(Icons.person_add_outlined, size: 16),
                        label: const Text('Add External Participant'),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: AppSearchableDropdown<String>(
                                  label: 'Pick Student from Student Management',
                                  value: null,
                                  items: _studentSearchResults.map((s) => '${s['id']}').toList(),
                                  itemLabel: (id) {
                                    final s = _studentSearchResults.where((x) => '${x['id']}' == id).firstOrNull;
                                    if (s == null) return id;
                                    return '${s['full_name']} (${s['class_name']} ${s['section_name']})';
                                  },
                                  onChanged: (id) {
                                    if (id == null) return;
                                    final s = _studentSearchResults.where((x) => '${x['id']}' == id).firstOrNull;
                                    if (s == null) return;
                                    setState(() {
                                      if (!_students.any((e) => '${e['student_profile_id']}' == id)) {
                                        _students.add({
                                          'student_profile_id': s['id'],
                                          'student_name': s['full_name'],
                                          'admission_number': s['admission_number'],
                                          'class_name': s['class_name'],
                                          'section_name': s['section_name'],
                                          'award_received': _rankCtrl.text.trim().isNotEmpty ? _rankCtrl.text.trim() : 'Winner',
                                          'photo_url': s['photo_url'],
                                          'consent_verified': true,
                                          'is_external': false,
                                        });
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 180,
                                child: TextField(
                                  decoration: const InputDecoration(labelText: 'Search Name / Adm No', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) {
                                    _studentQuery = v;
                                    _runStudentSearch();
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          for (int i = 0; i < _students.length; i++)
                            Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 2,
                                    child: TextFormField(
                                      initialValue: '${_students[i]['student_name'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Student Name', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _students[i]['student_name'] = v,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: '${_students[i]['class_name'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Class', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _students[i]['class_name'] = v,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: '${_students[i]['section_name'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Section', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _students[i]['section_name'] = v,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: TextFormField(
                                      initialValue: '${_students[i]['award_received'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Award / Position', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _students[i]['award_received'] = v,
                                    ),
                                  ),
                                  Checkbox(
                                    value: _students[i]['consent_verified'] != false,
                                    onChanged: (v) => setState(() => _students[i]['consent_verified'] = v ?? true),
                                  ),
                                  const Text('Consent', style: TextStyle(fontSize: 11)),
                                  IconButton(icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose), onPressed: () => setState(() => _students.removeAt(i))),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '5. Achievement Gallery',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(() => _gallery.add({'media_kind': 'image', 'media_url': '', 'caption': '', 'alt_text': '', 'is_cover': false, 'consent_verified': true})),
                        icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
                        label: const Text('Add Photo / Certificate'),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < _gallery.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                children: [
                                  Expanded(flex: 2, child: CMSInlineImageField(label: 'Media #${i + 1}', initialValue: '${_gallery[i]['media_url'] ?? ''}', onChanged: (v) => setState(() => _gallery[i]['media_url'] = v))),
                                  const SizedBox(width: 8),
                                  Expanded(child: TextFormField(initialValue: '${_gallery[i]['caption'] ?? ''}', decoration: const InputDecoration(labelText: 'Caption', isDense: true, border: OutlineInputBorder()), onChanged: (v) => _gallery[i]['caption'] = v)),
                                  Checkbox(value: _gallery[i]['is_cover'] == true, onChanged: (v) => setState(() => _gallery[i]['is_cover'] = v ?? false)),
                                  const Text('Cover', style: TextStyle(fontSize: 11)),
                                  IconButton(icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose), onPressed: () => setState(() => _gallery.removeAt(i))),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '6. From the Principal',
                      child: Column(
                        children: [
                          SwitchListTile(value: _princEnabled, title: const Text('Enable Principal Appreciation Section'), onChanged: (v) => setState(() => _princEnabled = v)),
                          if (_princEnabled) ...[
                            Row(
                              children: [
                                Expanded(child: CMSFormField(label: 'Principal Name', controller: _princNameCtrl)),
                                const SizedBox(width: 12),
                                Expanded(child: CMSFormField(label: 'Designation', controller: _princDesigCtrl)),
                                const SizedBox(width: 12),
                                Expanded(child: CMSInlineImageField(label: 'Principal Photo', initialValue: _princPhotoUrl, onChanged: (v) => setState(() => _princPhotoUrl = v))),
                              ],
                            ),
                            const SizedBox(height: 10),
                            CMSFormField(label: 'Appreciation Message', controller: _princMsgCtrl, maxLines: 3),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '7. Downloads (Certificates, Results & Reports)',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(() => _documents.add({'doc_type': 'Certificate', 'file_name': 'Achievement_Certificate.pdf', 'file_type': 'PDF', 'file_url': '', 'is_downloadable': true})),
                        icon: const Icon(Icons.upload_file_outlined, size: 16),
                        label: const Text('Add Document'),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < _documents.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: TextFormField(initialValue: '${_documents[i]['file_name'] ?? ''}', decoration: const InputDecoration(labelText: 'Document Name', isDense: true, border: OutlineInputBorder()), onChanged: (v) => _documents[i]['file_name'] = v)),
                                      const SizedBox(width: 8),
                                      SizedBox(width: 130, child: TextFormField(initialValue: '${_documents[i]['doc_type'] ?? 'Certificate'}', decoration: const InputDecoration(labelText: 'Doc Type', isDense: true, border: OutlineInputBorder()), onChanged: (v) => _documents[i]['doc_type'] = v)),
                                      IconButton(icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose), onPressed: () => setState(() => _documents.removeAt(i))),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  CMSInlineDocumentField(label: 'File URL / Upload', initialValue: '${_documents[i]['file_url'] ?? ''}', onChanged: (v) => setState(() => _documents[i]['file_url'] = v)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '8. Related Achievements',
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: relatedChoices.take(16).map((a) {
                          final aid = '${a['id']}';
                          return FilterChip(
                            label: Text('${a['title'] ?? ''}', overflow: TextOverflow.ellipsis),
                            selected: _relatedIds.contains(aid),
                            onSelected: (v) => setState(() => v ? _relatedIds.add(aid) : _relatedIds.remove(aid)),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: '9. Publishing & 10. SEO',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: CMSLookupDropdown(lookupKey: 'ACADEMIC_YEAR', label: 'Academic Session', value: _session, onChanged: (v) => setState(() => _session = v ?? '2026-27'))),
                              const SizedBox(width: 12),
                              Expanded(child: CMSCampusDropdown(campuses: widget.campuses, label: 'Campus Scope', value: _campusId, onChanged: (v) => setState(() => _campusId = v ?? 'all'))),
                              const SizedBox(width: 12),
                              Expanded(child: SwitchListTile(value: _isFeatured, title: const Text('Featured Showcase'), onChanged: (v) => setState(() => _isFeatured = v))),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: CMSFormField(label: 'Meta Title', controller: _seoTitleCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'SEO Canonical URL', controller: _seoUrlCtrl)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          CMSFormField(label: 'Meta Description', controller: _seoDescCtrl, maxLines: 2),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: CMSFormField(label: 'Keywords', controller: _seoKeywordsCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSInlineImageField(label: 'OG Social Image', initialValue: _ogImageUrl, onChanged: (v) => setState(() => _ogImageUrl = v))),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: ct.border))),
              child: Row(
                children: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  const Spacer(),
                  OutlinedButton(onPressed: _saving ? null : () => _save('draft'), child: const Text('Save Draft')),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _saving ? null : () => _save('in_review'), child: const Text('Submit for Approval')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _saving ? null : () => _save('published'),
                    icon: const Icon(Icons.publish_rounded, size: 17),
                    label: Text(_saving ? 'Saving...' : 'Publish'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
