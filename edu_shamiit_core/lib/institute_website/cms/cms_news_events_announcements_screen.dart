import 'package:edu_shamiit_core/services/system_lookup_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_provider.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// Website CMS -> News & Events -> Announcements, Categories & Details Inspector.
class WebsiteCmsNewsEventsAnnouncementsScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialEditId;

  const WebsiteCmsNewsEventsAnnouncementsScreen({
    super.key,
    this.initialTab = 0,
    this.initialEditId,
  });

  @override
  ConsumerState<WebsiteCmsNewsEventsAnnouncementsScreen> createState() =>
      _WebsiteCmsNewsEventsAnnouncementsScreenState();
}

class _WebsiteCmsNewsEventsAnnouncementsScreenState
    extends ConsumerState<WebsiteCmsNewsEventsAnnouncementsScreen> {
  late int _tabIndex;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _announcements = [];
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _campuses = [];

  String _search = '';
  String _categoryFilter = 'all';
  String _sessionFilter = 'all';
  String _statusFilter = 'all';
  String _priorityFilter = 'all';

  int _page = 1;
  int _pageSize = 10;

  Map<String, dynamic>? _selectedDetail;
  String? _selectedDetailId;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 2);
    _loadAll();
  }

  @override
  void didUpdateWidget(WebsiteCmsNewsEventsAnnouncementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      setState(() => _tabIndex = widget.initialTab.clamp(0, 2));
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
      final results = await Future.wait([
        repo.listCmsAnnouncements(
          category: _categoryFilter,
          academicSession: _sessionFilter,
          status: _statusFilter,
          priority: _priorityFilter,
          search: _search,
        ),
        repo.listAnnouncementCategories(),
        repo.fetchCampuses(),
      ]);
      if (!mounted) return;
      _announcements = results[0];
      _categories = results[1];
      _campuses = results[2];

      if (widget.initialEditId != null && widget.initialEditId!.isNotEmpty) {
        final match = _announcements.where((a) => '${a['id']}' == widget.initialEditId).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _openAnnouncementEditor(id: '${match['id']}');
          });
        }
      }

      if (_announcements.isNotEmpty) {
        final targetId = _selectedDetailId ?? '${_announcements.first['id']}';
        _selectedDetailId = targetId;
        _selectedDetail = await repo.getCmsAnnouncementDetail(targetId);
      } else {
        _selectedDetail = null;
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAnnouncementEditor({String? id}) async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    Map<String, dynamic>? detail;
    if (id != null && id.isNotEmpty) {
      detail = await repo.getCmsAnnouncementDetail(id);
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AnnouncementEditorDialog(
        detail: detail,
        categories: _categories,
        campuses: _campuses,
        allAnnouncements: _announcements,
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
        await _openAnnouncementEditor(id: id);
        return;
      }
      if (action == 'view') {
        final slug = (row['slug'] ?? id).toString();
        context.go('/news-events/announcements/$slug');
        return;
      }
      if (action == 'duplicate') {
        await repo.duplicateCmsAnnouncement(id);
        _snack('Announcement duplicated as draft');
      } else if (action == 'publish' || action == 'unpublish' || action == 'archive') {
        final full = await repo.getCmsAnnouncementDetail(id);
        final item = Map<String, dynamic>.from((full['item'] as Map?) ?? row);
        item['workflow_status'] = action == 'publish'
            ? 'published'
            : (action == 'archive' ? 'archived' : 'draft');
        await repo.upsertCmsAnnouncementFull(item);
        _snack('Status updated to ${item['workflow_status']}');
      } else if (action == 'delete') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Announcement'),
            content: Text('Delete "${row['title']}" permanently from Website CMS?'),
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
        await repo.deleteCmsAnnouncement(id);
        _snack('Announcement deleted');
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
              icon: Icons.campaign_rounded,
              title: 'News & Events — Announcements',
              subtitle:
                  'Manage public circulars, notices, categories, rich details, key information & downloadable attachments.',
              breadcrumbs: const [
                ('Website CMS', '/admin/website'),
                ('News & Events', '/admin/website/news-events/announcements'),
                ('Announcements', null),
              ],
              actions: [
                OutlinedButton.icon(
                  onPressed: () => context.go('/news-events/announcements'),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('View Public Page'),
                ),
                FilledButton.icon(
                  onPressed: () => _openAnnouncementEditor(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Announcement'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            CMSPillTabBar(
              selectedIndex: _tabIndex,
              onSelected: (i) {
                setState(() => _tabIndex = i);
                if (i == 0) context.go('/admin/website/news-events/announcements');
                if (i == 1) context.go('/admin/website/news-events/announcement-categories');
                if (i == 2) context.go('/admin/website/news-events/announcement-details');
              },
              tabs: [
                ('Announcements', Icons.campaign_outlined, '${_announcements.length}'),
                ('Announcement Categories', Icons.category_outlined, '${_categories.length}'),
                ('Announcement Details', Icons.article_outlined, null),
              ],
            ),
            const SizedBox(height: 18),
            if (_loading)
              const CMSLoadingState(label: 'Loading announcements...')
            else if (_error != null)
              CMSErrorState(message: _error!, onRetry: _loadAll)
            else if (_tabIndex == 0)
              _buildAnnouncementsListTab(ct)
            else if (_tabIndex == 1)
              _buildCategoriesTab(ct)
            else
              _buildDetailsInspectorTab(ct),
          ],
        ),
      ),
    );
  }

  Widget _buildAnnouncementsListTab(CmsTheme ct) {
    final total = _announcements.length;
    final published = _announcements.where((e) => e['workflow_status'] == 'published').length;
    final drafts = _announcements.where((e) => e['workflow_status'] != 'published').length;
    final featured = _announcements.where((e) => e['is_featured'] == true).length;
    final start = (_page - 1) * _pageSize;
    final visible = _announcements.skip(start).take(_pageSize).toList();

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
                    label: 'Total Announcements',
                    value: '$total',
                    badge: 'Synced & CMS',
                    icon: Icons.campaign_rounded,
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
                    label: 'Drafts & Review',
                    value: '$drafts',
                    badge: 'Pending',
                    icon: Icons.edit_note_rounded,
                    accent: CmsColors.amber,
                    tint: const Color(0xFFFFFBEB),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: CMSStatCard(
                    label: 'Featured / Important',
                    value: '$featured',
                    badge: 'Pinned',
                    icon: Icons.star_rounded,
                    accent: CmsColors.purple,
                    tint: const Color(0xFFF3E8FF),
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
              hint: 'Search title or description...',
              width: 240,
              onChanged: (v) {
                _search = v;
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ANNOUNCEMENT_CATEGORY',
              value: _categoryFilter,
              includeAllOption: true,
              allLabel: 'All Categories',
              width: 190,
              extraFallbackOptions: _categories
                  .map((c) => SystemLookupOption(code: '${c['name']}', label: '${c['name']}'))
                  .toList(),
              onChanged: (v) {
                _categoryFilter = v ?? 'all';
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ACADEMIC_YEAR',
              value: _sessionFilter,
              includeAllOption: true,
              allLabel: 'All Sessions',
              width: 160,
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
              width: 165,
              onChanged: (v) {
                _statusFilter = v ?? 'all';
                _loadAll();
              },
            ),
            CMSLookupDropdown(
              lookupKey: 'ANNOUNCEMENT_PRIORITY',
              value: _priorityFilter,
              includeAllOption: true,
              allLabel: 'All Priorities',
              width: 160,
              onChanged: (v) {
                _priorityFilter = v ?? 'all';
                _loadAll();
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        CMSDataTable(
          totalCount: _announcements.length,
          page: _page,
          pageSize: _pageSize,
          onPageChanged: (p) => setState(() => _page = p),
          onPageSizeChanged: (s) => setState(() {
            _pageSize = s;
            _page = 1;
          }),
          columns: const [
            'Announcement',
            'Category',
            'Pub. Date',
            'Session',
            'Priority',
            'Featured',
            'Status',
            'Created By',
            'Actions',
          ],
          rows: visible.map((r) {
            final prio = '${r['priority'] ?? 'normal'}'.toUpperCase();
            final prioColor = prio == 'URGENT'
                ? CmsColors.rose
                : (prio == 'IMPORTANT' ? CmsColors.amber : CmsColors.primary);
            return [
              SizedBox(
                width: 240,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${r['title'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700, color: ct.textDark, fontSize: 13),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      r['source_notification_id'] != null
                          ? 'ID: ${'${r['id']}'.substring(0, 8)} · Auto-synced'
                          : 'ID: ${'${r['id']}'.substring(0, 8)} · /${r['slug'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: ct.textMuted),
                    ),
                  ],
                ),
              ),
              Text('${r['category'] ?? 'Notices'}', style: TextStyle(fontSize: 12.5, color: ct.textDark)),
              Text('${r['effective_date'] ?? ''}', style: TextStyle(fontSize: 12, color: ct.textMuted)),
              Text('${r['academic_session'] ?? '2026-27'}', style: TextStyle(fontSize: 12, color: ct.textDark)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: prioColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(prio, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: prioColor)),
              ),
              Icon(
                r['is_featured'] == true ? Icons.star_rounded : Icons.star_border_rounded,
                size: 18,
                color: r['is_featured'] == true ? CmsColors.amber : ct.textMuted,
              ),
              CMSStatusBadge(status: '${r['workflow_status'] ?? 'draft'}'),
              Text('${r['created_by_name'] ?? 'Admin'}', style: TextStyle(fontSize: 12, color: ct.textMuted)),
              CMSActionMenu(
                actions: [
                  ('edit', 'Edit Announcement', Icons.edit_outlined, null),
                  ('view', 'View Public Page', Icons.open_in_new_rounded, null),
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
      title: 'Announcement Categories',
      subtitle: 'Organize circulars, notices, academic updates, examinations, and holiday alerts.',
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
        columns: const ['Order', 'Category Name', 'Slug', 'Records', 'Public Visible', 'Status', 'Actions'],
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
            Text('${c['usage_count'] ?? 0} items', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: ct.primary)),
            CMSStatusBadge(status: c['is_public_visible'] == true ? 'Visible' : 'Hidden'),
            CMSStatusBadge(status: c['is_active'] == true ? 'Active' : 'Inactive'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Edit',
                  onPressed: () => _openCategoryDialog(existing: c),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                if (!isSystem)
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () => _deleteCategory(c),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: CmsColors.rose),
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
          title: Text(existing == null ? 'Add Announcement Category' : 'Edit Category'),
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
                const SizedBox(height: 10),
                SwitchListTile(
                  value: isActive,
                  title: const Text('Active'),
                  onChanged: (v) => setS(() => isActive = v),
                ),
                SwitchListTile(
                  value: isPublic,
                  title: const Text('Public Website Visible'),
                  onChanged: (v) => setS(() => isPublic = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await ref.read(websiteCmsRepositoryProvider).upsertAnnouncementCategory({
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

  Future<void> _deleteCategory(Map<String, dynamic> cat) async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    final used = (cat['usage_count'] as num?)?.toInt() ?? 0;
    String? reassignTo;
    if (used > 0) {
      final others = _categories.where((c) => c['id'] != cat['id']).toList();
      if (others.isEmpty) {
        _snack('Cannot delete the only category while announcements exist.', isError: true);
        return;
      }
      reassignTo = '${others.first['name']}';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            title: const Text('Reassign & Delete Category'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$used announcement(s) currently use "${cat['name']}". Choose a replacement category before deletion:'),
                const SizedBox(height: 12),
                AppSearchableDropdown<String>(
                  value: reassignTo,
                  items: others.map((e) => '${e['name']}').toList(),
                  itemLabel: (v) => v,
                  onChanged: (v) => setS(() => reassignTo = v),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: CmsColors.rose),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Reassign & Delete'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
    }
    try {
      await repo.deleteAnnouncementCategory('${cat['id']}', reassignTo: reassignTo);
      _snack('Category deleted');
      await _loadAll();
    } catch (e) {
      _snack('$e', isError: true);
    }
  }

  Widget _buildDetailsInspectorTab(CmsTheme ct) {
    if (_announcements.isEmpty) {
      return CMSEmptyState(
        icon: Icons.article_outlined,
        title: 'No Announcements Yet',
        message: 'Create an announcement first to configure its detail page, key information, and attachments.',
        action: FilledButton.icon(
          onPressed: () => _openAnnouncementEditor(),
          icon: const Icon(Icons.add_rounded, size: 17),
          label: const Text('Add Announcement'),
        ),
      );
    }
    final item = Map<String, dynamic>.from((_selectedDetail?['item'] as Map?) ?? {});
    final keyInfo = (_selectedDetail?['key_information'] as List? ?? const []).whereType<Map>().toList();
    final attachments = (_selectedDetail?['attachments'] as List? ?? const []).whereType<Map>().toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CMSSectionCard(
          title: 'Announcement Detail Customizer',
          subtitle: 'Select an announcement to inspect & edit its public detail page, key info rows, instructions, and files.',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: _selectedDetailId == null
                    ? null
                    : () => context.go('/news-events/announcements/${item['slug'] ?? _selectedDetailId}'),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Open Public Detail'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _selectedDetailId == null ? null : () => _openAnnouncementEditor(id: _selectedDetailId),
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('Edit Full Details'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSearchableDropdown<String>(
                label: 'Select Announcement',
                value: _selectedDetailId,
                items: _announcements.map((a) => '${a['id']}').toList(),
                itemLabel: (id) {
                  final match = _announcements.where((a) => '${a['id']}' == id).firstOrNull;
                  return '${match?['title'] ?? id} (${match?['category'] ?? 'Notices'})';
                },
                onChanged: (id) async {
                  if (id == null) return;
                  setState(() => _selectedDetailId = id);
                  final detail = await ref.read(websiteCmsRepositoryProvider).getCmsAnnouncementDetail(id);
                  if (mounted) setState(() => _selectedDetail = detail);
                },
              ),
              const SizedBox(height: 18),
              if (item.isNotEmpty) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    CMSStatusBadge(status: '${item['workflow_status'] ?? 'draft'}'),
                    Chip(label: Text('Category: ${item['category'] ?? 'Notices'}')),
                    Chip(label: Text('Priority: ${item['priority'] ?? 'normal'}')),
                    Chip(label: Text('Views: ${item['views_count'] ?? 0}')),
                    Chip(label: Text('Department: ${item['posted_by_department'] ?? 'Administration'}')),
                  ],
                ),
                const SizedBox(height: 14),
                Text('${item['title'] ?? ''}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ct.heading)),
                const SizedBox(height: 6),
                Text('${item['short_description'] ?? item['summary'] ?? ''}', style: TextStyle(fontSize: 13.5, color: ct.textDark)),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ct.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ct.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Key Information (${keyInfo.length})', style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                            const SizedBox(height: 8),
                            if (keyInfo.isEmpty)
                              Text('No key information rows configured.', style: TextStyle(fontSize: 12, color: ct.textMuted))
                            else
                              for (final k in keyInfo)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text('• ${k['info_label']}: ${k['info_value']}', style: const TextStyle(fontSize: 12.5)),
                                ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ct.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ct.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Attachments (${attachments.length})', style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading)),
                            const SizedBox(height: 8),
                            if (attachments.isEmpty)
                              Text('No downloadable attachments configured.', style: TextStyle(fontSize: 12, color: ct.textMuted))
                            else
                              for (final a in attachments)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text('• ${a['file_name']} (${a['file_type']})', style: const TextStyle(fontSize: 12.5)),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AnnouncementEditorDialog extends ConsumerStatefulWidget {
  final Map<String, dynamic>? detail;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> campuses;
  final List<Map<String, dynamic>> allAnnouncements;

  const _AnnouncementEditorDialog({
    required this.detail,
    required this.categories,
    required this.campuses,
    required this.allAnnouncements,
  });

  @override
  ConsumerState<_AnnouncementEditorDialog> createState() => _AnnouncementEditorDialogState();
}

class _AnnouncementEditorDialogState extends ConsumerState<_AnnouncementEditorDialog> {
  final _titleCtrl = TextEditingController();
  final _slugCtrl = TextEditingController();
  final _shortCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final _instructionsCtrl = TextEditingController();
  final _deptCtrl = TextEditingController();
  final _seoTitleCtrl = TextEditingController();
  final _seoDescCtrl = TextEditingController();
  final _seoKeywordsCtrl = TextEditingController();
  final _seoUrlCtrl = TextEditingController();

  String _category = 'Notices';
  String _priority = 'normal';
  String _session = '2026-27';
  String _campusId = 'all';
  String _featuredImageUrl = '';
  String _thumbnailUrl = '';
  String _ogImageUrl = '';
  String _effectiveDate = '';
  String _publishFrom = '';
  String _publishUntil = '';
  bool _isFeatured = false;
  bool _showAsNew = true;
  bool _saving = false;

  late List<Map<String, dynamic>> _keyInfoRows;
  late List<Map<String, dynamic>> _attachments;
  late List<String> _relatedIds;

  @override
  void initState() {
    super.initState();
    final item = Map<String, dynamic>.from((widget.detail?['item'] as Map?) ?? {});
    _titleCtrl.text = '${item['title'] ?? ''}';
    _slugCtrl.text = '${item['slug'] ?? ''}';
    _shortCtrl.text = '${item['short_description'] ?? item['summary'] ?? ''}';
    _bodyCtrl.text = '${item['body_md'] ?? ''}';
    _instructionsCtrl.text = '${item['instructions_html'] ?? ''}';
    _deptCtrl.text = '${item['posted_by_department'] ?? 'Administration Office'}';
    _seoTitleCtrl.text = '${item['seo_title'] ?? ''}';
    _seoDescCtrl.text = '${item['seo_description'] ?? ''}';
    _seoUrlCtrl.text = '${item['seo_url'] ?? ''}';
    final kws = (item['seo_keywords'] as List? ?? const []).join(', ');
    _seoKeywordsCtrl.text = kws;

    _category = '${item['category'] ?? 'Notices'}';
    _priority = '${item['priority'] ?? 'normal'}';
    _session = '${item['academic_session'] ?? '2026-27'}';
    _campusId = item['campus_id'] != null ? '${item['campus_id']}' : 'all';
    _featuredImageUrl = '${item['featured_image_url'] ?? item['image_url'] ?? ''}';
    _thumbnailUrl = '${item['thumbnail_url'] ?? ''}';
    _ogImageUrl = '${item['og_image_url'] ?? ''}';
    _effectiveDate = '${item['effective_date'] ?? DateTime.now().toIso8601String().substring(0, 10)}';
    _publishFrom = item['publish_from'] != null ? '${item['publish_from']}'.substring(0, 10) : '';
    _publishUntil = item['publish_until'] != null ? '${item['publish_until']}'.substring(0, 10) : '';
    _isFeatured = item['is_featured'] == true;
    _showAsNew = item['show_as_new'] ?? true;

    _keyInfoRows = (widget.detail?['key_information'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => {
              'info_label': '${e['info_label'] ?? ''}',
              'info_value': '${e['info_value'] ?? ''}',
            })
        .toList();
    _attachments = (widget.detail?['attachments'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _relatedIds = (widget.detail?['related_ids'] as List? ?? const []).map((e) => '$e').toList();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _slugCtrl.dispose();
    _shortCtrl.dispose();
    _bodyCtrl.dispose();
    _instructionsCtrl.dispose();
    _deptCtrl.dispose();
    _seoTitleCtrl.dispose();
    _seoDescCtrl.dispose();
    _seoKeywordsCtrl.dispose();
    _seoUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _save(String status) async {
    if (_titleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Title is required')));
      return;
    }
    setState(() => _saving = true);
    try {
      final item = widget.detail?['item'] as Map?;
      await ref.read(websiteCmsRepositoryProvider).upsertCmsAnnouncementFull({
        if (item?['id'] != null) 'id': item!['id'],
        'title': _titleCtrl.text.trim(),
        'slug': _slugCtrl.text.trim().isEmpty ? null : _slugCtrl.text.trim(),
        'category': _category,
        'short_description': _shortCtrl.text.trim(),
        'body_md': _bodyCtrl.text.trim(),
        'instructions_html': _instructionsCtrl.text.trim(),
        'featured_image_url': _featuredImageUrl.isEmpty ? null : _featuredImageUrl,
        'thumbnail_url': _thumbnailUrl.isEmpty ? (_featuredImageUrl.isEmpty ? null : _featuredImageUrl) : _thumbnailUrl,
        'priority': _priority,
        'academic_session': _session,
        'campus_id': _campusId == 'all' ? null : _campusId,
        'effective_date': _effectiveDate.isEmpty ? null : _effectiveDate,
        'publish_from': _publishFrom.isEmpty ? null : _publishFrom,
        'publish_until': _publishUntil.isEmpty ? null : _publishUntil,
        'posted_by_department': _deptCtrl.text.trim(),
        'is_featured': _isFeatured,
        'show_as_new': _showAsNew,
        'workflow_status': status,
        'seo_title': _seoTitleCtrl.text.trim(),
        'seo_description': _seoDescCtrl.text.trim(),
        'seo_url': _seoUrlCtrl.text.trim(),
        'og_image_url': _ogImageUrl.isEmpty ? null : _ogImageUrl,
        'seo_keywords': _seoKeywordsCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        'key_information': _keyInfoRows,
        'attachments': _attachments,
        'related_ids': _relatedIds,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e'), backgroundColor: CmsColors.rose),
        );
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
    final currentId = '${(widget.detail?['item'] as Map?)?['id'] ?? ''}';
    final relatedChoices = widget.allAnnouncements.where((a) => '${a['id']}' != currentId).toList();

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: ct.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1020, maxHeight: 780),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: ct.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.campaign_rounded, color: ct.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.detail == null ? 'Add Announcement' : 'Edit Announcement',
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
                      title: 'Basic Information',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(flex: 2, child: CMSFormField(label: 'Announcement Title *', controller: _titleCtrl)),
                              const SizedBox(width: 12),
                              Expanded(child: CMSFormField(label: 'URL Slug', controller: _slugCtrl, hint: 'auto-generated-from-title')),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: AppSearchableDropdown<String>(
                                  label: 'Announcement Category',
                                  value: _category,
                                  items: catNames,
                                  itemLabel: (v) => v,
                                  onChanged: (v) => setState(() => _category = v ?? 'Notices'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CMSFormField(label: 'Department / Posted By', controller: _deptCtrl),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          CMSFormField(label: 'Short Description', controller: _shortCtrl, maxLines: 2),
                          const SizedBox(height: 12),
                          CMSRichTextEditor(
                            label: 'Full Description',
                            controller: _bodyCtrl,
                            minLines: 4,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: CMSInlineImageField(
                                  label: 'Featured Image',
                                  initialValue: _featuredImageUrl,
                                  onChanged: (v) => setState(() => _featuredImageUrl = v),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CMSInlineImageField(
                                  label: 'Thumbnail Image',
                                  initialValue: _thumbnailUrl,
                                  onChanged: (v) => setState(() => _thumbnailUrl = v),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'Publishing Information',
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  initialValue: _effectiveDate,
                                  decoration: const InputDecoration(labelText: 'Publication Date (YYYY-MM-DD)', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) => _effectiveDate = v,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CMSLookupDropdown(
                                  lookupKey: 'ACADEMIC_YEAR',
                                  label: 'Academic Session',
                                  value: _session,
                                  onChanged: (v) => setState(() => _session = v ?? '2026-27'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CMSCampusDropdown(
                                  campuses: widget.campuses,
                                  label: 'Campus Scope',
                                  value: _campusId,
                                  onChanged: (v) => setState(() => _campusId = v ?? 'all'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: CMSLookupDropdown(
                                  lookupKey: 'ANNOUNCEMENT_PRIORITY',
                                  label: 'Priority',
                                  value: _priority,
                                  onChanged: (v) => setState(() => _priority = v ?? 'normal'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  initialValue: _publishFrom,
                                  decoration: const InputDecoration(labelText: 'Publish From (YYYY-MM-DD)', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) => _publishFrom = v,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  initialValue: _publishUntil,
                                  decoration: const InputDecoration(labelText: 'Publish Until (YYYY-MM-DD)', isDense: true, border: OutlineInputBorder()),
                                  onChanged: (v) => _publishUntil = v,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: SwitchListTile(
                                  value: _isFeatured,
                                  title: const Text('Mark as Featured (Show in Important Notices)'),
                                  onChanged: (v) => setState(() => _isFeatured = v),
                                ),
                              ),
                              Expanded(
                                child: SwitchListTile(
                                  value: _showAsNew,
                                  title: const Text('Show "New" Label'),
                                  onChanged: (v) => setState(() => _showAsNew = v),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'Key Information Rows',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(() => _keyInfoRows.add({'info_label': '', 'info_value': ''})),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Add Row'),
                      ),
                      child: Column(
                        children: [
                          if (_keyInfoRows.isEmpty)
                            Text('Add fields like Applicable Classes, Examination Date, Venue, Contact Department.', style: TextStyle(fontSize: 12, color: ct.textMuted)),
                          for (int i = 0; i < _keyInfoRows.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      initialValue: '${_keyInfoRows[i]['info_label'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Label', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _keyInfoRows[i]['info_label'] = v,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 2,
                                    child: TextFormField(
                                      initialValue: '${_keyInfoRows[i]['info_value'] ?? ''}',
                                      decoration: const InputDecoration(labelText: 'Value', isDense: true, border: OutlineInputBorder()),
                                      onChanged: (v) => _keyInfoRows[i]['info_value'] = v,
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose),
                                    onPressed: () => setState(() => _keyInfoRows.removeAt(i)),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'Important Instructions',
                      child: CMSRichTextEditor(
                        label: 'Instructions (supports headings, bullet lists & HTML)',
                        controller: _instructionsCtrl,
                        minLines: 4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'Attachments',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(() => _attachments.add({
                              'file_name': 'Circular_Document.pdf',
                              'file_type': 'PDF',
                              'file_size_bytes': 0,
                              'file_url': '',
                              'is_downloadable': true,
                            })),
                        icon: const Icon(Icons.attach_file_rounded, size: 16),
                        label: const Text('Add Attachment'),
                      ),
                      child: Column(
                        children: [
                          if (_attachments.isEmpty)
                            Text('Upload PDFs, circulars, or date sheets.', style: TextStyle(fontSize: 12, color: ct.textMuted)),
                          for (int i = 0; i < _attachments.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextFormField(
                                          initialValue: '${_attachments[i]['file_name'] ?? ''}',
                                          decoration: const InputDecoration(labelText: 'Display File Name', isDense: true, border: OutlineInputBorder()),
                                          onChanged: (v) => _attachments[i]['file_name'] = v,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      SizedBox(
                                        width: 110,
                                        child: TextFormField(
                                          initialValue: '${_attachments[i]['file_type'] ?? 'PDF'}',
                                          decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                          onChanged: (v) => _attachments[i]['file_type'] = v,
                                        ),
                                      ),
                                      Checkbox(
                                        value: _attachments[i]['is_downloadable'] != false,
                                        onChanged: (v) => setState(() => _attachments[i]['is_downloadable'] = v ?? true),
                                      ),
                                      const Text('Allow DL', style: TextStyle(fontSize: 11)),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, color: CmsColors.rose),
                                        onPressed: () => setState(() => _attachments.removeAt(i)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  CMSInlineDocumentField(
                                    label: 'Upload / Pick File',
                                    initialValue: '${_attachments[i]['file_url'] ?? ''}',
                                    onChanged: (url) => setState(() => _attachments[i]['file_url'] = url),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'Related Announcements',
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: relatedChoices.take(16).map((a) {
                          final aid = '${a['id']}';
                          final selected = _relatedIds.contains(aid);
                          return FilterChip(
                            label: Text('${a['title'] ?? ''}', overflow: TextOverflow.ellipsis),
                            selected: selected,
                            onSelected: (v) => setState(() {
                              if (v) {
                                _relatedIds.add(aid);
                              } else {
                                _relatedIds.remove(aid);
                              }
                            }),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    CMSSectionCard(
                      title: 'SEO Configuration',
                      child: Column(
                        children: [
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
                              Expanded(child: CMSFormField(label: 'Keywords (comma-separated)', controller: _seoKeywordsCtrl)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CMSInlineImageField(
                                  label: 'Social Sharing (OG) Image',
                                  initialValue: _ogImageUrl,
                                  onChanged: (v) => setState(() => _ogImageUrl = v),
                                ),
                              ),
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
                  OutlinedButton(
                    onPressed: _saving ? null : () => _save('draft'),
                    child: const Text('Save Draft'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _save('in_review'),
                    child: const Text('Submit for Approval'),
                  ),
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
