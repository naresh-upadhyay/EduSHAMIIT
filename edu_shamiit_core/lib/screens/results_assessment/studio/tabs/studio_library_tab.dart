import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_provider.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class StudioLibraryTab extends ConsumerStatefulWidget {
  const StudioLibraryTab({super.key});
  @override
  ConsumerState<StudioLibraryTab> createState() => _StudioLibraryTabState();
}

class _StudioLibraryTabState extends ConsumerState<StudioLibraryTab> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(msg),
          backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Color _parseHex(dynamic hex, Color fallback) {
    final s = '${hex ?? ''}'.trim().replaceFirst('#', '');
    if (s.length == 6) {
      final v = int.tryParse('FF$s', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  Future<void> _openCreateWizard() async {
    final st = ref.read(studioProvider);
    final nameCtrl = TextEditingController();
    final cats = (st.lookups['document_categories'] as List? ?? [])
        .whereType<Map>()
        .toList();
    String docCategory =
        cats.isNotEmpty ? '${cats.first['code']}' : 'ANNUAL_REPORT_CARD';
    String docTypeLabel =
        cats.isNotEmpty ? '${cats.first['label']}' : 'Report Card';
    String paperSize = 'A4';
    String orientation = 'Portrait';
    String tier = 'INSTITUTE_SECONDARY';
    String? themeId = st.themes
            .where((t) => t['is_default'] == true)
            .firstOrNull?['id']
            ?.toString() ??
        st.themes.firstOrNull?['id']?.toString();
    final ayCtrl = TextEditingController(text: '2026-27');

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Create New Academic Template Wizard'),
          content: SizedBox(
            width: math.min(520, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Template Name *',
                        hintText: 'e.g., CBSE Term Report Card - Ocean Blue',
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Document Category (Lookup)',
                    value: docCategory,
                    items: cats.isNotEmpty
                        ? cats.map((c) => '${c['code']}').toList()
                        : const [
                            'ANNUAL_REPORT_CARD',
                            'SEMESTER_RESULT',
                            'MERIT_CERTIFICATE'
                          ],
                    itemLabel: (code) {
                      final m =
                          cats.where((c) => '${c['code']}' == code).firstOrNull;
                      return m != null
                          ? '${m['label']} (${m['category']})'
                          : code;
                    },
                    onChanged: (v) {
                      if (v != null) {
                        final m =
                            cats.where((c) => '${c['code']}' == v).firstOrNull;
                        setD(() {
                          docCategory = v;
                          docTypeLabel =
                              m != null ? '${m['label']}' : 'Report Card';
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                            controller: ayCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Academic Year',
                                border: OutlineInputBorder())),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Institution Tier',
                          value: tier,
                          items: const [
                            'INSTITUTE_EARLY',
                            'INSTITUTE_PRIMARY',
                            'INSTITUTE_SECONDARY',
                            'INSTITUTE',
                            'HIGHER_ED'
                          ],
                          itemLabel: (v) => v.replaceAll('_', ' '),
                          onChanged: (v) {
                            if (v != null) setD(() => tier = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Paper Size',
                          value: paperSize,
                          items: SystemLookupService.instance.cachedCodes('PAPER_SIZE', platformMode: false, fallback: const ['A4', 'A3', 'LETTER', 'LEGAL']),
                          itemLabel: (v) => v,
                          onChanged: (v) {
                            if (v != null) setD(() => paperSize = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Orientation',
                          value: orientation,
                          items: SystemLookupService.instance.cachedLabels('PAGE_ORIENTATION', platformMode: false, fallback: const ['Portrait', 'Landscape']),
                          itemLabel: (v) => v,
                          onChanged: (v) {
                            if (v != null) setD(() => orientation = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  if (st.themes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Starting Visual Theme',
                      value: themeId ?? '${st.themes.first['id']}',
                      items: st.themes.map((t) => '${t['id']}').toList(),
                      itemLabel: (id) =>
                          '${st.themes.firstWhere((e) => '${e['id']}' == id)['theme_name']}',
                      onChanged: (v) {
                        if (v != null) setD(() => themeId = v);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton.icon(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                final chosenTheme =
                    st.themes.where((t) => '${t['id']}' == themeId).firstOrNull;
                final thCfg = chosenTheme?['theme_config'] is Map
                    ? Map<String, dynamic>.from(
                        chosenTheme!['theme_config'] as Map)
                    : const <String, dynamic>{};
                Navigator.pop(ctx);
                final saved =
                    await ref.read(studioProvider.notifier).createNewTemplate({
                  'template_name': nameCtrl.text.trim(),
                  'document_category': docCategory,
                  'report_type': docTypeLabel.contains('Transcript')
                      ? 'Transcript'
                      : (docTypeLabel.contains('Certificate')
                          ? 'Certificate'
                          : 'Report Card'),
                  'academic_year': ayCtrl.text.trim(),
                  'paper_size': paperSize,
                  'layout': orientation,
                  'institution_tier': tier,
                  'theme_id': themeId,
                  'status': 'Draft',
                  'approval_status': 'DRAFT',
                  'branding_config': {
                    'style_key': tier == 'HIGHER_ED'
                        ? 'UNIVERSITY_CBCS_TRANSCRIPT'
                        : 'CBSE_CLASSIC_GRAPH',
                    'primary_color': '${thCfg['primary_color'] ?? '#1D4ED8'}',
                    'accent_color': '${thCfg['accent_color'] ?? '#0EA5E9'}',
                  },
                });
                if (saved != null) {
                  _toast('Draft created & opened in Visual Builder!');
                }
              },
              icon: const Icon(Icons.auto_fix_high_rounded,
                  size: 16, color: Colors.white),
              label: const Text('Create Draft & Open Builder',
                  style: TextStyle(color: Colors.white)),
              style:
                  ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openStartFromExistingDialog(Map<String, dynamic> src) async {
    final nameCtrl =
        TextEditingController(text: '${src['template_name']} (Copy)');
    bool copyTheme = true;
    bool copyBindings = true;
    bool copyRules = true;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Start From Existing Template'),
          content: SizedBox(
            width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                          labelText: 'New Template Name *',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                      title: const Text('Copy Theme, Colors & Borders'),
                      value: copyTheme,
                      onChanged: (v) => setD(() => copyTheme = v ?? true)),
                  CheckboxListTile(
                      title: const Text('Copy Dynamic Data Bindings'),
                      value: copyBindings,
                      onChanged: (v) => setD(() => copyBindings = v ?? true)),
                  CheckboxListTile(
                      title: const Text('Copy Grading & Assessment Rules'),
                      value: copyRules,
                      onChanged: (v) => setD(() => copyRules = v ?? true)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final created =
                    await StudioApiService.instance.duplicateTemplate(
                  '${src['id']}',
                  newName: nameCtrl.text.trim(),
                  copyTheme: copyTheme,
                  copyBindings: copyBindings,
                  copyRules: copyRules,
                );
                await ref.read(studioProvider.notifier).loadTemplates();
                if (created['id'] != null) {
                  await ref
                      .read(studioProvider.notifier)
                      .openTemplateInBuilder('${created['id']}');
                }
                _toast('Cloned cleanly without touching original template.');
              },
              style:
                  ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
              child: const Text('Clone & Customize',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openImportDialog() async {
    final jsonCtrl = TextEditingController();
    Map<String, dynamic>? preview;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Import EduSHAMIIT Template Package'),
          content: SizedBox(
            width: math.min(520, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: jsonCtrl,
                    maxLines: 7,
                    decoration: const InputDecoration(
                      labelText:
                          'Paste exported template JSON (edushamiit-template-v1)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (preview != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                          color: RaPalette.emerald.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              'Validated: ${(preview!['template']?['template_name']) ?? 'Template'}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                              'Pages: ${(preview!['validation']?['pages_count']) ?? 1} | Components: ${(preview!['validation']?['checked_components']) ?? 0}'),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            OutlinedButton(
              onPressed: () async {
                try {
                  final parsed =
                      jsonDecode(jsonCtrl.text) as Map<String, dynamic>;
                  final res = await StudioApiService.instance
                      .importTemplate(parsed, commit: false);
                  setD(() => preview = res);
                } catch (e) {
                  _toast('Invalid package: $e', isError: true);
                }
              },
              child: const Text('Validate Preview'),
            ),
            ElevatedButton(
              onPressed: () async {
                try {
                  final parsed =
                      jsonDecode(jsonCtrl.text) as Map<String, dynamic>;
                  await StudioApiService.instance
                      .importTemplate(parsed, commit: true);
                  if (ctx.mounted) Navigator.pop(ctx);
                  await ref.read(studioProvider.notifier).loadTemplates();
                  _toast('Template package imported safely as Draft.');
                } catch (e) {
                  _toast('Import rejected: $e', isError: true);
                }
              },
              style:
                  ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
              child: const Text('Import Template',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportTemplate(Map<String, dynamic> tpl) async {
    try {
      final pkg =
          await StudioApiService.instance.exportTemplate('${tpl['id']}');
      final raw = const JsonEncoder.withIndent('  ').convert(pkg);
      await raSaveAndOpenBytes(
          '${'${tpl['template_name']}'.replaceAll(' ', '_')}.edutpl.json',
          utf8.encode(raw));
      _toast(
          'Exported sanitized template package (zero student data included).');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Future<void> _previewPdf(Map<String, dynamic> tpl) async {
    try {
      final bytes = await StudioApiService.instance.renderPreviewPdfBytes(tpl);
      await raSaveAndOpenBytes(
          '${'${tpl['template_name']}'.replaceAll(' ', '_')}_preview.pdf',
          bytes);
      _toast('Generated sample PDF preview.');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final t = RaThemeColors.of(context);
    final kpis = st.libraryKpis;
    final cats = (st.lookups['document_categories'] as List? ?? [])
        .whereType<Map>()
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(
              label: 'Total Templates',
              value: '${kpis['total_templates'] ?? st.templatesTotal}',
              icon: Icons.collections_bookmark_rounded,
              color: RaPalette.primary),
          RaKpiItem(
              label: 'Published',
              value: '${kpis['published_templates'] ?? 0}',
              icon: Icons.verified_rounded,
              color: RaPalette.emerald),
          RaKpiItem(
              label: 'Drafts / Revisions',
              value: '${kpis['draft_templates'] ?? 0}',
              icon: Icons.edit_document,
              color: RaPalette.amber),
          RaKpiItem(
              label: 'Awaiting Approval',
              value: '${kpis['awaiting_approval'] ?? 0}',
              icon: Icons.hourglass_bottom_rounded,
              color: RaPalette.purple),
          RaKpiItem(
              label: 'Favorites',
              value: '${kpis['favorites_count'] ?? 0}',
              icon: Icons.star_rounded,
              color: Colors.orange),
        ]),
        const SizedBox(height: 12),
        RaSectionCard(
          title: 'Template Library (${st.templatesTotal})',
          icon: Icons.folder_copy_rounded,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: _openImportDialog,
                icon: const Icon(Icons.file_upload_outlined, size: 15),
                label: const Text('Import Package'),
              ),
              IconButton(
                tooltip: st.libGridView
                    ? 'Switch to List View'
                    : 'Switch to Grid View',
                onPressed: () =>
                    ref.read(studioProvider.notifier).toggleLibraryViewMode(),
                icon: Icon(st.libGridView
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded),
              ),
              ElevatedButton.icon(
                onPressed: _openCreateWizard,
                icon: const Icon(Icons.add_rounded,
                    size: 16, color: Colors.white),
                label: const Text('New Template',
                    style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(
                    backgroundColor: RaPalette.primary),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Filter Toolbar
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(search: v),
                      decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 17),
                          hintText: 'Search templates...',
                          border: OutlineInputBorder()),
                    ),
                  ),
                  SizedBox(
                    width: 260,
                    child: AppSearchableDropdown<String>(
                      label: 'Category',
                      value: st.libCategory,
                      items: ['ALL', ...cats.map((c) => '${c['code']}')],
                      itemLabel: (c) => c == 'ALL'
                          ? 'All Categories'
                          : '${cats.where((e) => '${e['code']}' == c).firstOrNull?['label'] ?? c}',
                      onChanged: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(category: v ?? 'ALL'),
                    ),
                  ),
                  SizedBox(
                    width: 215,
                    child: AppSearchableDropdown<String>(
                      label: 'Sort',
                      value: st.libSortBy,
                      items: const [
                        'updated_at',
                        'template_name',
                        'is_default'
                      ],
                      itemLabel: (s) => s == 'updated_at'
                          ? 'Recently Modified'
                          : (s == 'template_name'
                              ? 'Template Name'
                              : 'Default First'),
                      onChanged: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(sortBy: v ?? 'updated_at'),
                    ),
                  ),
                  ChoiceChip(
                      label: const Text('All'),
                      selected: !st.libFavoritesOnly &&
                          !st.libIncludeArchived &&
                          st.libStatus == 'ALL',
                      onSelected: (_) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(
                              favoritesOnly: false,
                              includeArchived: false,
                              status: 'ALL')),
                  ChoiceChip(
                      label: const Text('Favorites'),
                      selected: st.libFavoritesOnly,
                      onSelected: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(favoritesOnly: v)),
                  ChoiceChip(
                      label: const Text('Drafts'),
                      selected: st.libStatus == 'DRAFT',
                      onSelected: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(status: v ? 'DRAFT' : 'ALL')),
                  ChoiceChip(
                      label: const Text('Published'),
                      selected: st.libStatus == 'PUBLISHED',
                      onSelected: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(
                              status: v ? 'PUBLISHED' : 'ALL')),
                  ChoiceChip(
                      label: const Text('Archived'),
                      selected: st.libIncludeArchived,
                      onSelected: (v) => ref
                          .read(studioProvider.notifier)
                          .updateLibraryFilters(
                              includeArchived: v,
                              status: v ? 'ARCHIVED' : 'ALL')),
                ],
              ),
              const SizedBox(height: 14),

              if (st.templates.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                      child: Text(
                          'No templates match the selected criteria. Click "New Template" to create one.')),
                )
              else if (st.libGridView)
                LayoutBuilder(
                  builder: (_, c) {
                    final cols =
                        c.maxWidth >= 1050 ? 3 : (c.maxWidth >= 660 ? 2 : 1);
                    final cardW = (c.maxWidth - (cols - 1) * 12) / cols;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: st.templates
                          .map((tpl) => SizedBox(
                              width: cardW, child: _buildTemplateCard(tpl, t)))
                          .toList(),
                    );
                  },
                )
              else
                Column(
                    children: st.templates
                        .map((tpl) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child:
                                _buildTemplateCard(tpl, t, compactList: true)))
                        .toList()),

              const SizedBox(height: 12),
              RaPaginationBar(
                page: st.templatesPage,
                pageSize: st.templatesPageSize,
                totalCount: st.templatesTotal,
                onPageChanged: (p) => ref
                    .read(studioProvider.notifier)
                    .updateLibraryFilters(page: p),
                onPageSizeChanged: (ps) => ref
                    .read(studioProvider.notifier)
                    .updateLibraryFilters(pageSize: ps, page: 1),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTemplateCard(Map<String, dynamic> tpl, RaThemeColors t,
      {bool compactList = false}) {
    final branding = tpl['branding_config'] is Map
        ? Map<String, dynamic>.from(tpl['branding_config'] as Map)
        : const <String, dynamic>{};
    final pCol = _parseHex(branding['primary_color'], RaPalette.primary);
    final isFav = tpl['is_favorite'] == true;
    final isArch = tpl['is_archived'] == true;
    final isDef = tpl['is_default'] == true;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.inputFill,
        borderRadius: BorderRadius.circular(12),
        border:
            Border.all(color: isDef ? pCol : t.border, width: isDef ? 1.6 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compactList)
            // Live miniature document preview thumbnail
            Container(
              height: 108,
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: t.border),
              ),
              child: Column(
                children: [
                  Container(
                    height: 28,
                    decoration: BoxDecoration(
                        color: pCol,
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(7))),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                            '${tpl['report_type'] ?? 'REPORT CARD'}'
                                .toUpperCase(),
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800)),
                        Text('${tpl['paper_size']} • ${tpl['layout']}',
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 8.5)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          Container(height: 8, color: const Color(0xFFE2E8F0)),
                          Container(
                              height: 22,
                              decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFFCBD5E1)))),
                          Row(children: [
                            Expanded(
                                child: Container(
                                    height: 10,
                                    color: pCol.withValues(alpha: 0.16))),
                            const SizedBox(width: 6),
                            Expanded(
                                child: Container(
                                    height: 10,
                                    color: const Color(0xFFD1FAE5))),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${tpl['template_name'] ?? 'Template'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RaFonts.poppins(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: t.textPrimary),
                ),
              ),
              IconButton(
                tooltip: isFav ? 'Remove Favorite' : 'Mark Favorite',
                visualDensity: VisualDensity.compact,
                onPressed: () => ref
                    .read(studioProvider.notifier)
                    .toggleFavorite('${tpl['id']}', !isFav),
                icon: Icon(
                    isFav ? Icons.star_rounded : Icons.star_border_rounded,
                    color: isFav ? Colors.amber : t.textMuted,
                    size: 19),
              ),
            ],
          ),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              if (isDef) const RaStatusChip('DEFAULT'),
              RaStatusChip(
                  '${tpl['approval_status'] ?? tpl['status'] ?? 'DRAFT'}'),
              RaStatusChip('${tpl['version_label'] ?? 'v1.0'}'),
              RaStatusChip('${tpl['pages_count'] ?? 1}p'),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Theme: ${tpl['theme_name'] ?? 'Ocean Blue'} • Assignments: ${tpl['assignment_count'] ?? 0} • AY: ${tpl['academic_year'] ?? '2026-27'}',
            style: TextStyle(fontSize: 11, color: t.textSecondary),
          ),
          Text(
            'Modified by ${tpl['created_by_name'] ?? 'Admin'} • ${(tpl['updated_at'] ?? '').toString().split('T').first}',
            style: TextStyle(fontSize: 10.5, color: t.textMuted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ElevatedButton.icon(
                onPressed: () => ref
                    .read(studioProvider.notifier)
                    .openTemplateInBuilder('${tpl['id']}'),
                icon: const Icon(Icons.design_services_rounded,
                    size: 14, color: Colors.white),
                label: const Text('Edit in Builder',
                    style: TextStyle(fontSize: 11.5, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                    backgroundColor: pCol,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6)),
              ),
              OutlinedButton.icon(
                onPressed: () => _openStartFromExistingDialog(tpl),
                icon: const Icon(Icons.copy_all_rounded, size: 14),
                label: const Text('Clone', style: TextStyle(fontSize: 11.5)),
              ),
              OutlinedButton.icon(
                onPressed: () => _previewPdf(tpl),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 14),
                label: const Text('PDF', style: TextStyle(fontSize: 11.5)),
              ),
              OutlinedButton.icon(
                onPressed: () => _exportTemplate(tpl),
                icon: const Icon(Icons.download_outlined, size: 14),
                label: const Text('Export', style: TextStyle(fontSize: 11.5)),
              ),
              if (isArch)
                OutlinedButton(
                  onPressed: () => ref
                      .read(studioProvider.notifier)
                      .restoreTemplate('${tpl['id']}'),
                  child:
                      const Text('Restore', style: TextStyle(fontSize: 11.5)),
                )
              else
                OutlinedButton(
                  onPressed: () => ref
                      .read(studioProvider.notifier)
                      .archiveTemplate('${tpl['id']}'),
                  child:
                      const Text('Archive', style: TextStyle(fontSize: 11.5)),
                ),
              if (!isDef)
                IconButton(
                  tooltip: 'Delete Template',
                  onPressed: () async {
                    try {
                      await ref
                          .read(studioProvider.notifier)
                          .deleteTemplate('${tpl['id']}');
                      _toast('Template deleted cleanly.');
                    } catch (e) {
                      _toast(e.toString(), isError: true);
                    }
                  },
                  icon: const Icon(Icons.delete_outline,
                      color: RaPalette.rose, size: 18),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
