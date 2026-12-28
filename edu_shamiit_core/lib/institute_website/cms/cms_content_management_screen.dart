import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 5 — Unified Content Management & Workflow Approvals (`/admin/website/content`).
class WebsiteCmsContentScreen extends ConsumerStatefulWidget {
  const WebsiteCmsContentScreen({super.key});

  @override
  ConsumerState<WebsiteCmsContentScreen> createState() => _WebsiteCmsContentScreenState();
}

class _WebsiteCmsContentScreenState extends ConsumerState<WebsiteCmsContentScreen> {
  bool _loading = true;
  String? _error;
  String _contentType = 'news';
  String _statusFilter = 'all';
  String _categoryFilter = 'all';
  String _campusId = 'all';
  String _search = '';
  int _page = 1;
  int _pageSize = 10;

  Map<String, dynamic> _stats = {};
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _campuses = [];

  static const _typeTabs = [
    ('news', 'News & Articles', Icons.newspaper_rounded),
    ('announcement', 'Announcements', Icons.campaign_outlined),
    ('achievement', 'Achievements', Icons.emoji_events_outlined),
    ('leadership', 'Leadership', Icons.groups_outlined),
    ('testimonial', 'Testimonials', Icons.format_quote_rounded),
    ('accreditation', 'Accreditations', Icons.verified_outlined),
    ('policy', 'Policies', Icons.policy_outlined),
    ('faq', 'FAQs', Icons.help_outline_rounded),
    ('programmes', 'Programmes', Icons.menu_book_outlined),
    ('facilities', 'Facilities', Icons.apartment_outlined),
    ('campus_life', 'Campus Life', Icons.celebration_outlined),
    ('galleries', 'Gallery Albums', Icons.photo_library_outlined),
    ('principal_message', 'Principal Message', Icons.record_voice_over_outlined),
    ('timeline', 'Our Journey', Icons.timeline_rounded),
    ('download', 'Download Forms', Icons.download_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final statsFuture = repo.getContentStats();
      final campusesFuture = repo.fetchCampuses();
      _stats = await statsFuture;
      _campuses = await campusesFuture;
      await _loadItems();
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadItems() async {
    final repo = ref.read(websiteCmsRepositoryProvider);
    List<Map<String, dynamic>> list;
    if (_contentType == 'programmes') {
      list = await repo.listProgrammes();
    } else if (_contentType == 'facilities') {
      list = await repo.listFacilities();
    } else if (_contentType == 'campus_life') {
      list = await repo.listCampusLife();
    } else if (_contentType == 'galleries') {
      list = await repo.listGalleries();
    } else {
      list = await repo.listContent(
        _contentType,
        status: _statusFilter,
        category: _categoryFilter,
        campusId: _campusId,
        search: _search,
      );
    }
    if (mounted) {
      setState(() {
        _items = list;
        _page = 1;
      });
    }
  }

  Future<void> _openEditor([Map<String, dynamic>? item]) async {
    final isEdit = item != null;
    final titleCtrl = TextEditingController(text: (item?['title'] ?? item?['name'] ?? '').toString());
    final subtitleCtrl = TextEditingController(text: (item?['subtitle'] ?? item?['academic_level'] ?? '').toString());
    final summaryCtrl = TextEditingController(text: (item?['summary'] ?? '').toString());
    final bodyCtrl = TextEditingController(text: (item?['body_md'] ?? item?['description_md'] ?? '').toString());
    final imgCtrl = TextEditingController(text: (item?['image_url'] ?? item?['cover_image_url'] ?? '').toString());
    final docCtrl = TextEditingController(text: (item?['document_url'] ?? '').toString());
    final authorCtrl = TextEditingController(text: (item?['author_name'] ?? item?['coordinator_name'] ?? '').toString());
    String cat = (item?['category'] ?? (_contentType == 'facilities' ? 'classrooms' : 'Academics')).toString();
    String subType = (item?['section_type'] ?? 'co_curricular').toString();
    String status = (item?['workflow_status'] ?? 'published').toString();
    String campusId = (item?['campus_id'] ?? 'all').toString();
    bool isFeatured = item?['is_featured'] == true;
    bool consentOk = item?['consent_verified'] != false;
    final formKey = GlobalKey<FormState>();

    final ct = CmsTheme.of(context);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: ct.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('${isEdit ? 'Edit' : 'Create'} ${_typeTabs.firstWhere((e) => e.$1 == _contentType).$2}', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
          content: SizedBox(
            width: 580,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CMSFormField(label: _contentType == 'programmes' ? 'Programme Name' : 'Title', controller: titleCtrl, required: true),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: CMSLookupDropdown(
                            lookupKey: _contentType == 'facilities'
                                ? 'CMS_FACILITY_CATEGORY'
                                : (_contentType == 'campus_life' ? 'CMS_CAMPUS_LIFE_TYPE' : 'CMS_CONTENT_CATEGORY'),
                            value: _contentType == 'campus_life' ? subType : cat,
                            label: _contentType == 'campus_life' ? 'Section Type' : 'Category',
                            onChanged: (v) => setDlg(() {
                              if (_contentType == 'campus_life') {
                                subType = v ?? subType;
                              } else {
                                cat = v ?? cat;
                              }
                            }),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: CMSCampusDropdown(
                            campuses: _campuses,
                            value: campusId,
                            label: 'Campus',
                            onChanged: (v) => setDlg(() => campusId = v ?? 'all'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: CMSFormField(label: 'Subtitle / Role / Level', controller: subtitleCtrl)),
                        const SizedBox(width: 10),
                        Expanded(child: CMSFormField(label: 'Author / Coordinator', controller: authorCtrl)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CMSFormField(label: 'Short Summary', controller: summaryCtrl, maxLines: 2),
                    const SizedBox(height: 10),
                    CMSRichTextEditor(label: 'Detailed Content', controller: bodyCtrl, minLines: 4),
                    const SizedBox(height: 10),
                    CMSImageUploader(label: 'Featured Image', controller: imgCtrl, onChanged: () => setDlg(() {})),
                    const SizedBox(height: 10),
                    if (_contentType == 'policy' || _contentType == 'download' || _contentType == 'announcement' || docCtrl.text.trim().isNotEmpty)
                      CMSDocumentUploader(
                        label: 'Document / PDF Attachment',
                        controller: docCtrl,
                        onChanged: () => setDlg(() {}),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: CMSLookupDropdown(
                            lookupKey: 'CMS_WORKFLOW_STATUS',
                            value: status,
                            label: 'Workflow Status',
                            onChanged: (v) => setDlg(() => status = v ?? status),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: isFeatured,
                            title: const Text('Featured', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                            onChanged: (v) => setDlg(() => isFeatured = v),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: consentOk,
                      title: const Text('Consent Verified for Public Website', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                      onChanged: (v) => setDlg(() => consentOk = v),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final repo = ref.read(websiteCmsRepositoryProvider);
                final cid = campusId == 'all' ? null : campusId;
                if (_contentType == 'programmes') {
                  await repo.upsertProgramme({
                    if (isEdit) 'id': item['id'],
                    'name': titleCtrl.text.trim(),
                    'academic_level': subtitleCtrl.text.trim(),
                    'summary': summaryCtrl.text.trim(),
                    'description_md': bodyCtrl.text,
                    'image_url': imgCtrl.text.trim(),
                    'is_featured': isFeatured,
                    'is_published': status == 'published',
                  });
                } else if (_contentType == 'facilities') {
                  await repo.upsertFacility({
                    if (isEdit) 'id': item['id'],
                    'title': titleCtrl.text.trim(),
                    'subtitle': subtitleCtrl.text.trim(),
                    'category': cat,
                    'summary': summaryCtrl.text.trim(),
                    'description_md': bodyCtrl.text,
                    'image_url': imgCtrl.text.trim(),
                    'is_featured': isFeatured,
                    'is_published': status == 'published',
                  });
                } else if (_contentType == 'campus_life') {
                  await repo.upsertCampusLife({
                    if (isEdit) 'id': item['id'],
                    'section_type': subType,
                    'title': titleCtrl.text.trim(),
                    'summary': summaryCtrl.text.trim(),
                    'description_md': bodyCtrl.text,
                    'coordinator_name': authorCtrl.text.trim(),
                    'image_url': imgCtrl.text.trim(),
                    'is_featured': isFeatured,
                    'is_published': status == 'published',
                  });
                } else if (_contentType == 'galleries') {
                  await repo.upsertGallery({
                    if (isEdit) 'id': item['id'],
                    'title': titleCtrl.text.trim(),
                    'category': cat,
                    'description': summaryCtrl.text.trim(),
                    'cover_image_url': imgCtrl.text.trim(),
                    'is_featured': isFeatured,
                    'is_published': status == 'published',
                  });
                } else {
                  await repo.upsertContent(_contentType, {
                    if (isEdit) 'id': item['id'],
                    'title': titleCtrl.text.trim(),
                    'subtitle': subtitleCtrl.text.trim(),
                    'summary': summaryCtrl.text.trim(),
                    'body_md': bodyCtrl.text,
                    'category': cat,
                    'campus_id': cid,
                    'image_url': imgCtrl.text.trim(),
                    'document_url': docCtrl.text.trim(),
                    'author_name': authorCtrl.text.trim(),
                    'workflow_status': status,
                    'is_featured': isFeatured,
                    'consent_verified': consentOk,
                  });
                }
                ref.invalidate(websiteCmsRepositoryProvider);
                ref.invalidate(instituteWebsiteProvider);
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              child: const Text('Save Content'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) _loadAll();
  }

  Future<void> _workflowAction(Map<String, dynamic> item, String nextStatus) async {
    String? reason;
    if (nextStatus == 'draft') {
      final rCtrl = TextEditingController();
      reason = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Return for Changes'),
          content: CMSFormField(label: 'Reviewer Note / Rejection Reason', controller: rCtrl, maxLines: 2),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, rCtrl.text.trim()), child: const Text('Submit')),
          ],
        ),
      );
      if (reason == null) return;
    }
    await ref.read(websiteCmsRepositoryProvider).transitionContentWorkflow(_contentType, item['id'].toString(), nextStatus, reason: reason);
    ref.invalidate(instituteWebsiteProvider);
    _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _loadAll);

    final ct = CmsTheme.of(context);
    final byType = (_stats['by_type'] as Map?) ?? const {};
    final paged = _items.skip((_page - 1) * _pageSize).take(_pageSize).toList();
    final supportsWorkflow = !{'programmes', 'facilities', 'campus_life', 'galleries'}.contains(_contentType);

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.article_outlined,
            title: 'Website CMS – Content Management',
            subtitle: 'Create, approve and publish news, events, announcements, policies, programmes & facilities.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Content Management', null)],
            actions: [
              ElevatedButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Text('Add ${_typeTabs.firstWhere((e) => e.$1 == _contentType).$2}'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Square Category Cards Strip matching Content Management Mockup 1:1
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _typeTabs.map((t) {
                final sel = _contentType == t.$1;
                final count = _typeCount(t.$1, byType);
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: InkWell(
                    onTap: () {
                      setState(() => _contentType = t.$1);
                      _loadItems();
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 118,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      decoration: BoxDecoration(
                        color: sel ? ct.primary : ct.card,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: sel ? ct.primary : ct.border),
                      ),
                      child: Column(
                        children: [
                          Icon(t.$3, size: 22, color: sel ? Colors.white : ct.primary),
                          const SizedBox(height: 6),
                          Text(t.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: sel ? Colors.white : ct.textDark)),
                          const SizedBox(height: 3),
                          Text('$count', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: sel ? Colors.white : ct.heading)),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),

          LayoutBuilder(
            builder: (_, c) {
              final cols = c.maxWidth >= 900 ? 5 : 2;
              const sp = 12.0;
              final w = (c.maxWidth - sp * (cols - 1)) / cols;
              return Wrap(
                spacing: sp,
                runSpacing: sp,
                children: [
                  SizedBox(width: w, child: CMSStatCard(label: 'Total Content', value: '${_stats['total_content'] ?? 0}', icon: Icons.folder_copy_outlined)),
                  SizedBox(width: w, child: CMSStatCard(label: 'Published', value: '${_stats['published'] ?? 0}', icon: Icons.public, accent: CmsColors.emerald, tint: const Color(0xFFECFDF5))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Drafts', value: '${_stats['draft'] ?? 0}', icon: Icons.edit_note, accent: CmsColors.purple, tint: const Color(0xFFF5F3FF))),
                  SizedBox(width: w, child: CMSStatCard(label: 'In Review', value: '${_stats['in_review'] ?? 0}', icon: Icons.rate_review_outlined, accent: CmsColors.amber, tint: const Color(0xFFFFFBEB))),
                  SizedBox(width: w, child: CMSStatCard(label: 'Archived', value: '${_stats['archived'] ?? 0}', icon: Icons.archive_outlined, accent: CmsColors.textMuted, tint: const Color(0xFFF1F5F9))),
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          CMSSectionCard(
            child: CMSFilterBar(
              children: [
                CMSSearchField(
                  width: 240,
                  hint: 'Search title or summary...',
                  onChanged: (q) {
                    _search = q;
                    _loadItems();
                  },
                ),
                CMSLookupDropdown(
                  lookupKey: 'CMS_CONTENT_CATEGORY',
                  value: _categoryFilter,
                  includeAllOption: true,
                  allLabel: 'All Categories',
                  width: 170,
                  onChanged: (v) {
                    _categoryFilter = v ?? 'all';
                    _loadItems();
                  },
                ),
                CMSLookupDropdown(
                  lookupKey: 'CMS_WORKFLOW_STATUS',
                  value: _statusFilter,
                  includeAllOption: true,
                  allLabel: 'All Status',
                  width: 155,
                  onChanged: (v) {
                    _statusFilter = v ?? 'all';
                    _loadItems();
                  },
                ),
                CMSCampusDropdown(
                  campuses: _campuses,
                  value: _campusId,
                  width: 175,
                  onChanged: (v) {
                    _campusId = v ?? 'all';
                    _loadItems();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (paged.isEmpty)
            CMSEmptyState(
              icon: Icons.article_outlined,
              title: 'No items in this category yet',
              message: 'Add your first item above. Approved & published entries automatically sync to your public website.',
              action: ElevatedButton.icon(onPressed: () => _openEditor(), icon: const Icon(Icons.add), label: const Text('Add First Item')),
            )
          else
            CMSDataTable(
              columns: const ['Item', 'Category', 'Campus', 'Status', 'Author', 'Actions'],
              totalCount: _items.length,
              page: _page,
              pageSize: _pageSize,
              onPageChanged: (p) => setState(() => _page = p),
              onPageSizeChanged: (ps) => setState(() {
                _pageSize = ps;
                _page = 1;
              }),
              rows: paged.map((it) {
                final title = (it['title'] ?? it['name'] ?? '').toString();
                final st = supportsWorkflow ? (it['workflow_status'] ?? 'draft').toString() : ((it['is_published'] == false) ? 'draft' : 'published');
                return [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WebsiteMediaImage(
                        url: (it['image_url'] ?? it['cover_image_url'] ?? '').toString(),
                        fallbackAsset: 'campus_front_banner.png',
                        width: 42,
                        height: 32,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 230),
                        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: ct.heading)),
                      ),
                    ],
                  ),
                  Text((it['category'] ?? it['section_type'] ?? 'General').toString(), style: TextStyle(fontSize: 12, color: ct.textDark)),
                  Text((it['campus_name'] ?? 'All Campuses').toString(), style: TextStyle(fontSize: 12, color: ct.textDark)),
                  CMSStatusBadge(status: st),
                  Text((it['updated_by_name'] ?? it['author_name'] ?? it['coordinator_name'] ?? 'Admin').toString(), style: TextStyle(fontSize: 12, color: ct.textDark)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(onPressed: () => _openEditor(it), icon: const Icon(Icons.edit_outlined, size: 18), visualDensity: VisualDensity.compact),
                      if (supportsWorkflow)
                        CMSActionMenu(
                          actions: [
                            ('edit', 'Edit', Icons.edit_outlined, null),
                            ('in_review', 'Submit for Review', Icons.send_outlined, CmsColors.amber),
                            ('approved', 'Approve', Icons.verified_outlined, ct.primary),
                            ('published', 'Publish', Icons.public_rounded, CmsColors.emerald),
                            ('draft', 'Return for Changes', Icons.undo_rounded, CmsColors.purple),
                            ('archived', 'Archive', Icons.archive_outlined, ct.textMuted),
                            ('delete', 'Delete', Icons.delete_outline, CmsColors.rose),
                          ],
                          onSelected: (act) async {
                            if (act == 'edit') {
                              _openEditor(it);
                            } else if (act == 'delete') {
                              final ok = await showCMSConfirmationDialog(context, title: 'Delete Content?', message: 'Remove "$title"?');
                              if (!ok) return;
                              await ref.read(websiteCmsRepositoryProvider).deleteContent(_contentType, it['id'].toString());
                              _loadAll();
                            } else {
                              _workflowAction(it, act);
                            }
                          },
                        ),
                    ],
                  ),
                ];
              }).toList(),
            ),
        ],
      ),
    );
  }

  int _typeCount(String key, Map byType) {
    if (key == 'programmes') return (_stats['programmes_count'] as num?)?.toInt() ?? 0;
    if (key == 'facilities') return (_stats['facilities_count'] as num?)?.toInt() ?? 0;
    if (key == 'campus_life') return (_stats['campus_life_count'] as num?)?.toInt() ?? 0;
    if (key == 'galleries') return (_stats['gallery_albums_count'] as num?)?.toInt() ?? 0;
    return (byType[key] as num?)?.toInt() ?? 0;
  }
}
